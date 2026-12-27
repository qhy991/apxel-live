import AppKit

@MainActor
final class ComputerAgent {
    enum Event {
        case status(String,String), review(String,String,NSImage?), question(String)
        case finished(String,String), failed(String)
    }

    private final class Run {
        var goal: String
        var pid: pid_t
        var history = [String]()
        var uncertain: String?
        var attemptedNamedClick = false
        var steps = 0
        var quiet = 0
        var expected: String? {
            guard let start = goal.range(of:"直到看到「",options:.backwards),
                  let end = goal[start.upperBound...].firstIndex(of:"」"),
                  end != start.upperBound else { return nil }
            return String(goal[start.upperBound..<end])
        }
        var stepTitle: String { "电脑任务 · 第 \(steps) 步" }
        init(_ goal: String, _ pid: pid_t) { self.goal = goal; self.pid = pid }
    }
    private enum Gate {
        case start, action(ComputerAction,ComputerView), answer, running
    }
    private let desktop: Desktop
    private let brain: Inference
    private var current: Run?
    private var parked: Run?
    private var gate = Gate.running
    private var expiry: TimeInterval = 0
    private var task: Task<Void,Never>?
    var event: ((Event) -> Void)?
    var active: Bool { current != nil }
    var resumable: Bool { parked != nil && !active }
    var awaitingAnswer: Bool { if case .answer = gate { return active }; return false }

    init(desktop: Desktop, brain: Inference) { self.desktop = desktop; self.brain = brain }

    func start(_ goal: String, pid: pid_t) {
        pause()
        guard !goal.isEmpty, goal.unicodeScalars.count <= 380 else {
            event?(.failed("请用 1 至 380 个字说明电脑任务。"))
            return
        }
        current = Run(goal,pid)
        review(.start, "开始电脑任务？", scope(goal,pid), nil)
    }

    private func scope(_ goal: String, _ pid: pid_t) -> String {
        let name = NSRunningApplication(processIdentifier:pid)?.localizedName ?? "前台窗口"
        return "\(goal)\n从\(name)开始。本机读取窗口和截图，自动操作普通控件。坐标点击、拖动、按键和输入前再确认。按 Esc 暂停。"
    }

    private func review(_ gate: Gate, _ title: String, _ body: String, _ preview: NSImage?) {
        self.gate = gate
        expiry = ProcessInfo.processInfo.systemUptime + 60
        event?(.review(title,body,preview))
    }

    func pause() {
        guard let run = current else { return }
        current = nil
        parked = run.attemptedNamedClick ? nil : run
        task?.cancel()
        task = nil
        gate = .running
        brain.cancel()
    }

    func clear() { pause(); parked = nil }

    func resume(pid: pid_t) {
        guard !active, let run = parked else { return }
        guard run.pid == pid else { event?(.failed("请先切回原任务的应用再继续。")); return }
        current = run
        parked = nil
        let last = run.history.last.map { "\n上次进度 · " + $0 } ?? ""
        let warning = run.uncertain.map { "\n上次操作「\($0)」结果不确定，将重新观察，禁止重复执行。" } ?? ""
        review(.start, "重新观察并继续？", scope(run.goal,pid) + last + warning, nil)
    }

    func answer(_ text: String) {
        guard awaitingAnswer, let run = current, !text.isEmpty else { return }
        let next = run.goal + "\n用户补充：" + text
        guard next.unicodeScalars.count <= 450 else { event?(.question("补充内容过长，请简短说明。")); return }
        run.goal = next
        launch(run)
    }

    func confirm() {
        guard let run = current else { return }
        let approved: (ComputerAction,ComputerView)?
        switch gate {
        case .start: approved = nil
        case .action(let action,let view): approved = (action,view)
        default: return
        }
        guard ProcessInfo.processInfo.systemUptime <= expiry else {
            pause()
            event?(.failed("预览已过期。请恢复任务并重新观察。"))
            return
        }
        launch(run,approved)
    }

    private func launch(_ run: Run, _ approved: (ComputerAction,ComputerView)? = nil) {
        gate = .running
        event?(.status("电脑任务", "正在核对目标窗口…"))
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                let after: ComputerView?
                if let (action,view) = approved { after = try await self.dispatch(action,view,run,confirmed:true) }
                else { after = nil }
                try await self.loop(run,after:after)
            } catch {
                guard !Task.isCancelled, self.current === run else { return }
                self.pause()
                self.event?(.failed(error.localizedDescription))
            }
        }
    }

    private func check(_ run: Run) throws {
        try Task.checkCancellation()
        guard run === current else { throw CancellationError() }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == run.pid else {
            throw DeskError("目标应用已离开前台，任务已暂停。")
        }
    }

    private func open(_ target: LaunchTarget, _ run: Run) async throws {
        guard target.aliases.contains(where:run.goal.lowercased().contains) else {
            throw DeskError("目标应用没有出现在指令中，已停止。")
        }
        try check(run)
        let app = try await MacAction.open(target)
        try Task.checkCancellation()
        run.pid = app.processIdentifier
        try await Task.sleep(for:.milliseconds(350))
        try check(run)
        run.history.append("已切换至 " + target.name)
    }

    private func loop(_ run: Run, after: ComputerView?) async throws {
        if run.steps == 0, case .open(let app, nil) = Intent.parse(run.goal) {
            try await open(app,run)
            finish(app.name, app.destination == nil ? "已核实应用在前台。" : "已请求打开首页，未确认网页加载。")
            return
        }
        var observed = after
        while run.steps < 18 {
            try check(run)
            run.steps += 1
            if run.steps == 1, let first = run.goal.split(whereSeparator:{ "，,。".contains($0) }).first,
               case .open(let app,nil) = Intent.parse(String(first)) {
                try await open(app,run)
            }
            event?(.status(run.stepTitle,"正在读取窗口与控件…"))
            let view: ComputerView
            if let latest = observed {
                view = latest
                observed = nil
            } else {
                view = try await desktop.agentView(pid:run.pid)
            }
            try check(run)
            let expected = run.expected
            if let expected, visible(expected,in:view) {
                finish("已核对窗口",expected)
                return
            }
            if let direct = ComputerAction.direct(run.goal) {
                guard run.uncertain == nil else { throw DeskError("按键已发出，窗口变化未确认。请核对结果。") }
                if let effect = run.history.last, run.quiet == 0 {
                    finish("已核对操作",effect)
                    return
                }
                review(.action(direct,view),run.stepTitle + " · 确认按键",view.windowTitle + "\n" + direct.description(view.labels),nil)
                return
            }
            if run.history.isEmpty, run.uncertain == nil,
               let click = try ComputerAction.namedClick(run.goal,in:view.controls,complete:view.controlsComplete) {
                // The button can disappear before readback. Never re-plan or replay this one-shot click.
                run.attemptedNamedClick = true
                guard try await dispatch(click,view,run,confirmed:false) != nil,
                      run.uncertain == nil, let effect = run.history.last else {
                    throw DeskError("未确认点击结果，已停止。请核对目标窗口。")
                }
                finish("已核对操作",effect)
                return
            }
            var context = run.history
            if let uncertain = run.uncertain { context.append("\(uncertain)已发出，结果未知，禁止重复操作") }
            let goal = run.quiet == 0 && run.uncertain == nil ? run.goal : nil
            let map = try await Task.detached(priority:.userInitiated) { [jpeg=view.jpeg,labels=view.labels] in
                try VisualGrounding(jpeg:jpeg,labels:labels,goal:goal,checkingResult:expected != nil)
            }.value
            try check(run)
            if let expected, matches(expected,in:map.recognizedText) {
                finish("已核对窗口",expected)
                return
            }
            let (prompt,count) = ComputerPrompt.command(goal:run.goal,history:context,labels:map.labels,app:view.windowTitle)
            event?(.status(run.stepTitle, (context.last.map { $0 + "\n" } ?? "") + "MiniCPM-o 正在判断下一步…"))
            let line = try await brain.plan(map.jpeg,prompt:prompt)
            try check(run)
            let proposed: ComputerAction
            do { proposed = try ComputerAction.parse(line,count:count) }
            catch {
                try retry(run, "上一条输出格式无效。只给一个合法动作，如 click #1。")
                continue
            }
            guard let action = map.resolve(proposed) else {
                try retry(run,"缩略图无法确认目标，未操作。请按完整画面重新判断。")
                continue
            }
            let description = action.description(view.labels)
            switch action {
            case .wait:
                try retry(run,"已等待界面更新")
                try await Task.sleep(for:.milliseconds(600))
            case .ask(let question):
                run.history.append("已询问：" + question)
                gate = .answer
                event?(.question(question))
                return
            case .done(let evidence):
                let after = try await desktop.agentView(pid:run.pid)
                try check(run)
                let required = run.expected ?? evidence
                let found = try await verified(required,in:after)
                try check(run)
                if found {
                    finish("已核对窗口",required)
                    return
                }
                observed = after
                try retry(run,"窗口未找到完成依据，请观察后给出可见的结果原文或询问用户。")
            case .open(let target):
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != target.bundleID else {
                    try retry(run,"该应用已在前台，请继续下一步。")
                    continue
                }
                try await open(target,run)
            default:
                if let previous = run.uncertain {
                    if case .type = action, previous.hasPrefix("输入「") {
                        throw DeskError("之前的文字尚未核实。请核对内容，再发出新的任务。")
                    }
                    guard previous != description else { throw DeskError("上次操作结果未确认，已阻止重复执行。") }
                }
                if try desktop.agentNeedsReview(action,in:view) {
                    let preview = ComputerPrompt.preview(view.jpeg,for:action)
                    review(.action(action,view),run.stepTitle + " · 确认操作",view.windowTitle + "\n" + description,preview)
                    return
                }
                observed = try await dispatch(action,view,run,confirmed:false)
            }
        }
        throw DeskError("本次已观察 18 轮，任务仍未核实完成。请重新说明剩余目标。")
    }

    private func dispatch(_ action: ComputerAction, _ view: ComputerView, _ run: Run, confirmed: Bool) async throws -> ComputerView? {
        try check(run)
        let description = action.description(view.labels)
        event?(.status(run.stepTitle,description))
        let previous = run.uncertain
        run.uncertain = description
        let effect: String?
        do {
            effect = try await desktop.agentPerform(action,in:view,confirmed:confirmed,requireUniqueButton:run.attemptedNamedClick)
        } catch is ComputerStale {
            try check(run)
            run.uncertain = previous
            try retry(run,"窗口变化，已放弃旧动作。请重新定位。")
            return nil
        }
        try check(run)
        try await Task.sleep(for:.milliseconds(300))
        let after = try await desktop.agentView(pid:run.pid)
        try check(run)
        if let effect {
            run.history.append(description + "，" + effect)
            run.uncertain = nil
        } else {
            if case .type = action { throw DeskError("输入已发出，未确认文字，已暂停以避免重复输入。") }
            guard view.labels != after.labels || view.jpeg != after.jpeg else {
                try retry(run,description + "后没有观察到变化，请换一种方式。")
                return after
            }
            run.history.append(description + "，窗口画面有变化")
            run.uncertain = nil
        }
        run.quiet = 0
        return after
    }

    private func retry(_ run: Run,_ feedback: String) throws {
        run.history.append(feedback)
        run.quiet += 1
        guard run.quiet <= 2 else { throw DeskError("连续三次没有可验证的进展，已暂停。") }
    }

    private func matches(_ text: String,in content: String) -> Bool {
        let compact = { (s:String) in s.filter { !$0.isWhitespace }.lowercased() }
        let needle = compact(text)
        return !needle.isEmpty && compact(content).contains(needle)
    }

    private func visible(_ text: String,in view: ComputerView) -> Bool {
        if matches(text,in:view.windowTitle) { return true }
        return view.labels.contains { label in
            let parts = label.split(separator:" ",maxSplits:1)
            return parts.count == 2 && matches(text,in:String(parts[1]))
        }
    }

    private func verified(_ text: String,in view: ComputerView) async throws -> Bool {
        if visible(text,in:view) { return true }
        guard let cg = NSBitmapImageRep(data:view.jpeg)?.cgImage else { return false }
        return try await matches(text,in:Screen.read(cg))
    }

    private func finish(_ title: String, _ body: String) {
        current = nil
        gate = .running
        event?(.finished(title,body))
    }
}
