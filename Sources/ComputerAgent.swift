import AppKit

@MainActor
struct ComputerSequence {
    enum Step: Equatable {
        case open(LaunchTarget), button(String), key(String), type(String)
    }

    let steps: [Step]
    let expected: String?

    init?(_ goal: String) throws {
        if CalculatorSidebar(goal) != nil || ScreenAnswer.recognizes(goal) { return nil }
        if case .open(_, nil) = Intent.parse(goal) { return nil }
        let text = goal.trimmingCharacters(in:.whitespacesAndNewlines)
        let invalid = DeskError("无法安全解析完整的操作顺序，未执行。请按步骤说明，输入原文请用「」括起。")
        var parts = [String]()
        var start = text.startIndex
        // Quoted button names and literal input can themselves contain separators.
        for match in text.matches(of: #/「[^「」\r\n]*」|[，,。]\h*(?:然后|再)?|然后|再(?=打开|启动|点击|按下|输入|向[上下])/#) {
            if match.0.hasPrefix("「") { continue }
            if match.0 == "。" && match.range.upperBound == text.endIndex { break }
            parts.append(String(text[start..<match.range.lowerBound]).trimmingCharacters(in:.whitespaces))
            start = match.range.upperBound
        }
        guard !parts.isEmpty else { return nil }
        parts.append(String(text[start...]).trimmingCharacters(in:CharacterSet(charactersIn:" 。！!")))
        if let proof = parts.last?.wholeMatch(of:#/直到看到「([^「」\r\n]+)」/#) {
            expected = String(proof.1)
            parts.removeLast()
        } else { expected = nil }
        guard parts.count > 1 else { return nil }
        func command(_ part: String) -> Bool {
            part.firstMatch(of:#/^(?:请)?(?:帮我)?(?:打开|启动|切换到|点击|按下|输入|向下|向上|下一页|上一页)/#) != nil
        }
        guard command(parts[0]), parts.dropFirst().contains(where:{ command($0) || Desktop.blocked($0,subrole:"") }) else { return nil }
        guard parts.count <= 18, text.rangeOfCharacter(from:.controlCharacters) == nil else { throw invalid }
        steps = try parts.map { phrase in
            let part = phrase.replacing(#/^(?:请)?(?:帮我)?/#, with:"")
            if let label = ComputerAction.buttonTitle(part) {
                guard !Desktop.blocked(label,subrole:"") else { throw invalid }
                return .button(label)
            }
            if let typed = part.wholeMatch(of:#/输入\h*「([^「」]+)」/#) { return .type(String(typed.1)) }
            if case .open(let app,nil) = Intent.parse(part), app.destination == nil { return .open(app) }
            if part.wholeMatch(of:#/[\p{L}\p{N}+\h]+/#) != nil, case .key(let key) = ComputerAction.direct(part),
               ["cmd+f","cmd+l","cmd+t","pagedown","pageup","tab","shift+tab"].contains(key) {
                return .key(key)
            }
            throw invalid
        }
    }
}

@MainActor
final class ComputerAgent {
    enum Event {
        case status(String,String, planning: Bool = false), review(String,String,NSImage?), question(String)
        case finished(String,String), failed(String)
    }

    private final class Run {
        let guideOnly: Bool
        let sequence: ComputerSequence?
        var sequenceWindow: CGWindowID?
        var goal: String
        var pid: pid_t
        var history = [String]()
        var uncertain: String?
        var attemptedNamedClick = false
        var steps = 0
        var quiet = 0
        var expected: String? {
            if let sequence { return sequence.expected }
            guard let start = goal.range(of:"直到看到「",options:.backwards),
                  let end = goal[start.upperBound...].firstIndex(of:"」"),
                  end != start.upperBound else { return nil }
            return String(goal[start.upperBound..<end])
        }
        var stepTitle: String {
            let name = guideOnly ? "只引导" : "电脑任务"
            if let sequence { return "\(name) · 第 \(steps+1) / \(sequence.steps.count) 步" }
            return "\(name) · 第 \(steps) 步"
        }
        init(_ goal: String, _ pid: pid_t, guideOnly: Bool, sequence: ComputerSequence?) {
            self.sequence = sequence
            self.goal = goal
            self.pid = pid
            self.guideOnly = guideOnly
        }
    }
    private enum Gate {
        case start, action(ComputerAction,ComputerView), answer, running
        // A hint carries no executable action or stale controls into the next observation.
        case hint(String, LaunchTarget?)
    }
    private let desktop: Desktop
    private let brain: Inference
    private var previousAnswer: ScreenAnswer?
    func forgetAnswer() { previousAnswer = nil }
    private var current: Run?
    private var parked: Run?
    private var gate = Gate.running
    private var expiry: TimeInterval = 0
    private var task: Task<Void,Never>?
    var event: ((Event) -> Void)?
    var active: Bool { current != nil }
    var reviewGoal: String? { if case .start = gate { return current?.goal }; return nil }
    var resumable: Bool { parked != nil && !active }
    var awaitingAnswer: Bool { if case .answer = gate { return active }; return false }
    var showingHint: Bool { if case .hint = gate { return active }; return false }

    init(desktop: Desktop, brain: Inference) { self.desktop = desktop; self.brain = brain }

    func start(_ goal: String, pid: pid_t, guideOnly: Bool = false) {
        pause()
        guard !goal.isEmpty, goal.unicodeScalars.count <= 380 else {
            event?(.failed("请用 1 至 380 个字说明电脑任务。"))
            return
        }
        parked = nil
        if !ScreenAnswer.isFollowUp(goal) { forgetAnswer() }
        let sequence: ComputerSequence?
        do { sequence = try ComputerSequence(goal) }
        catch { event?(.failed(error.localizedDescription)); return }
        let run = Run(goal,pid,guideOnly:guideOnly,sequence:sequence)
        current = run
        review(.start, guideOnly ? "开始引导？" : "开始电脑任务？", scope(run), nil)
    }

    private func scope(_ run: Run) -> String {
        let name = NSRunningApplication(processIdentifier:run.pid)?.localizedName ?? "前台窗口"
        let instructions = run.guideOnly
            ? "每次只提示一步。请手动操作，再点「重新观察」。"
            : "自动操作普通控件。坐标点击、拖动、按键和输入前再确认。"
        let order = run.sequence.map { "共 \($0.steps.count) 步，已\(run.guideOnly ? "提示" : "完成") \(run.steps) 步。\n" } ?? ""
        return "\(run.goal)\n\(order)从\(name)开始。本机读取窗口和截图，\(instructions)按 Esc 暂停。"
    }

    private func review(_ gate: Gate, _ title: String, _ body: String, _ preview: NSImage?) {
        self.gate = gate
        expiry = ProcessInfo.processInfo.systemUptime + 60
        event?(.review(title,body,preview))
    }

    func pause() {
        guard let run = current else { return }
        current = nil
        parked = run.attemptedNamedClick || (run.sequence != nil && run.uncertain != nil) ? nil : run
        task?.cancel()
        task = nil
        gate = .running
        brain.cancel()
    }

    func clear() { pause(); parked = nil; forgetAnswer() }

    func resume(pid: pid_t) {
        guard !active, let run = parked else { return }
        guard run.pid == pid else { event?(.failed("请先切回原任务的应用再继续。")); return }
        current = run
        parked = nil
        let last = run.history.last.map { "\n上次进度 · " + $0 } ?? ""
        let warning = run.uncertain.map { "\n上次操作「\($0)」结果不确定，将重新观察，禁止重复执行。" } ?? ""
        review(.start, "重新观察并继续？", scope(run) + last + warning, nil)
    }

    func answer(_ text: String, reviewFirst: Bool = false) {
        guard awaitingAnswer, let run = current, !text.isEmpty else { return }
        let next = run.goal + "\n用户补充：" + text
        guard next.unicodeScalars.count <= 450 else { event?(.question("补充内容过长，请简短说明。")); return }
        run.goal = next
        if reviewFirst { review(.start, "按补充信息继续？",scope(run),nil) }
        else { launch(run) }
    }

    func confirm() {
        guard let run = current else { return }
        guard ProcessInfo.processInfo.systemUptime <= expiry else {
            pause()
            event?(.failed("预览已过期。请恢复任务并重新观察。"))
            return
        }
        switch gate {
        case .start: launch(run)
        case .action(let action,let view): launch(run,(action,view))
        case .hint(let hint,let target):
            if let target {
                guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == target.bundleID else {
                    review(gate,"只引导 · 等待目标应用","请手动\(hint)，并让它保持在前台。",nil)
                    return
                }
                run.pid = app.processIdentifier
                if case .open(_,nil) = Intent.parse(run.goal) {
                    finish("已核对前台应用",target.destination == nil ? "\(target.name) 已在前台。" : "Chrome 已在前台，请自行核对网页。")
                    return
                }
            }
            if run.sequence != nil {
                run.steps += 1
                if target != nil { run.sequenceWindow = nil }
            }
            run.history.append("上次提示：\(hint)，结果未知，请根据新画面核对。")
            run.quiet = 0
            launch(run)
        default: return
        }
    }

    private func launch(_ run: Run, _ approved: (ComputerAction,ComputerView)? = nil) {
        gate = .running
        event?(.status("电脑任务", "正在核对目标窗口…"))
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                if let sequence = run.sequence {
                    try await self.follow(sequence,run,approved)
                    return
                }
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

    private func open(_ target: LaunchTarget, _ run: Run) async throws -> Bool {
        guard target.aliases.contains(where:run.goal.lowercased().contains) else {
            throw DeskError("目标应用没有出现在指令中，已停止。")
        }
        try check(run)
        if run.guideOnly {
            let hint = ComputerAction.open(target).description([])
            review(.hint(hint,target),"只引导 · 请切换应用","请手动\(hint)，并让它保持在前台。",nil)
            return false
        }
        let app = try await MacAction.open(target)
        try Task.checkCancellation()
        run.pid = app.processIdentifier
        try await Task.sleep(for:.milliseconds(350))
        try check(run)
        run.history.append("已切换至 " + target.name)
        return true
    }

    private func guide(_ action: ComputerAction, _ view: ComputerView, _ run: Run) throws {
        _ = try desktop.agentNeedsReview(action,in:view)
        let hint = action.description(view.labels)
        review(.hint(hint,nil),run.stepTitle,view.windowTitle + "\n请手动" + hint,
               ComputerPrompt.preview(view.jpeg,for:action,controls:view.controls))
    }

    private func follow(_ sequence: ComputerSequence, _ run: Run, _ approved: (ComputerAction,ComputerView)?) async throws {
        var approval = approved
        while run.steps < sequence.steps.count {
            try check(run)
            let step = sequence.steps[run.steps]
            if case .open(let target) = step {
                if !run.guideOnly { run.uncertain = "打开" + target.name }
                guard try await open(target,run) else { return }
                run.uncertain = nil
                run.sequenceWindow = nil
            } else {
                let action: ComputerAction
                let view: ComputerView
                let confirmed = approval != nil
                if let accepted = approval {
                    (action,view) = accepted
                    approval = nil
                } else {
                    view = try await desktop.agentView(pid:run.pid)
                    try check(run)
                    guard run.sequenceWindow == nil || run.sequenceWindow == view.windowID else { throw ComputerStale() }
                    run.sequenceWindow = view.windowID
                    switch step {
                    case .open: throw ComputerStale()
                    case .button(let label):
                        guard let click = try ComputerAction.uniqueButton(label,in:view.controls,complete:view.controlsComplete)
                        else { throw DeskError("未找到「\(label)」，后续操作已暂停。") }
                        action = click
                    case .key(let key): action = .key(key)
                    case .type(let text): action = .type(text)
                    }
                    if run.guideOnly { return try guide(action,view,run) }
                    if try desktop.agentNeedsReview(action,in:view) {
                        review(.action(action,view),run.stepTitle + " · 确认操作",view.windowTitle + "\n" + action.description(view.labels),nil)
                        return
                    }
                }
                if case .button = step { run.attemptedNamedClick = true }
                guard try await dispatch(action,view,run,confirmed:confirmed) != nil, run.uncertain == nil else {
                    throw DeskError("无法核实第 \(run.steps+1) 步，后续操作已停止。")
                }
                run.attemptedNamedClick = false
            }
            run.steps += 1
        }
        try check(run)
        if let expected = sequence.expected {
            let view = try await desktop.agentView(pid:run.pid)
            try check(run)
            guard run.sequenceWindow == nil || view.windowID == run.sequenceWindow,
                  try await verified(expected,in:view) else {
                throw DeskError("已走完步骤，未看到「\(expected)」。继续只重新观察。")
            }
            try check(run)
            finish("已核对窗口",expected)
        } else if run.guideOnly {
            finish("引导结束","已提示 \(run.steps) 步，请自行核对结果。")
        } else {
            finish("顺序操作结束","已执行 \(run.steps) 步。"+(run.history.last ?? ""))
        }
    }

    private func loop(_ run: Run, after: ComputerView?) async throws {
        if run.steps == 0, case .open(let app, nil) = Intent.parse(run.goal) {
            guard try await open(app,run) else { return }
            finish(app.name, app.destination == nil ? "已核实应用在前台。" : "已请求打开首页，未确认网页加载。")
            return
        }
        if !run.guideOnly, run.steps == 0, let sidebar = CalculatorSidebar(run.goal),
           sidebar.opensCalculator || NSRunningApplication(processIdentifier:run.pid)?.bundleIdentifier == LaunchTarget.calculator.bundleID {
            if sidebar.opensCalculator {
                guard try await open(.calculator, run) else { return }
            }
            try check(run)
            run.attemptedNamedClick = true
            let result = try await desktop.setCalculatorSidebar(sidebar,pid:run.pid)
            try check(run)
            finish("计算器",result)
            return
        }
        if run.steps == 0, ScreenAnswer.recognizes(run.goal) {
            try check(run)
            let view = try await desktop.agentView(pid:run.pid)
            try check(run)
            let question = try ScreenAnswer.prompt(run.goal, previous:previousAnswer,
                                                   pid:view.pid, window:view.windowID)
            event?(.status("屏幕问答","MiniCPM-o 正在阅读当前窗口…",planning:true))
            let answer = try await brain.plan(view.jpeg,prompt:question)
            try check(run)
            let fresh = try await desktop.agentView(pid:run.pid)
            try check(run)
            guard view.windowID == fresh.windowID, view.windowTitle == fresh.windowTitle else {
                throw DeskError("窗口已变化，请回到原窗口重新提问。")
            }
            previousAnswer = ScreenAnswer(pid:view.pid,window:view.windowID,question:run.goal,answer:answer)
            finish("屏幕问答",answer)
            return
        }
        var observed = after
        while run.steps < 18 {
            try check(run)
            run.steps += 1
            if run.steps == 1 {
                if case .open(let app,.some) = Intent.parse(run.goal) {
                    guard try await open(app,run) else { return }
                } else if let first = run.goal.split(whereSeparator:{ "，,。".contains($0) }).first,
                          case .open(let app,nil) = Intent.parse(String(first)) {
                    guard try await open(app,run) else { return }
                }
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
            if (!run.guideOnly || run.history.isEmpty), let direct = ComputerAction.direct(run.goal) {
                if run.guideOnly { return try guide(direct,view,run) }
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
                if run.guideOnly { return try guide(click,view,run) }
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
            event?(.status(run.stepTitle, (context.last.map { $0 + "\n" } ?? "") + "MiniCPM-o 正在判断下一步…",planning:true))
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
                if run.guideOnly {
                    review(.hint(description,nil),run.stepTitle,"请等待页面更新，再点「重新观察」。",nil)
                    return
                }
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
                guard try await open(target,run) else { return }
            default:
                if run.guideOnly { return try guide(action,view,run) }
                if let previous = run.uncertain {
                    if case .type = action, previous.hasPrefix("输入「") {
                        throw DeskError("之前的文字尚未核实。请核对内容，再发出新的任务。")
                    }
                    guard previous != description else { throw DeskError("上次操作结果未确认，已阻止重复执行。") }
                }
                if try desktop.agentNeedsReview(action,in:view) {
                    let preview = ComputerPrompt.preview(view.jpeg,for:action,controls:view.controls)
                    review(.action(action,view),run.stepTitle + " · 确认操作",view.windowTitle + "\n" + description,preview)
                    return
                }
                observed = try await dispatch(action,view,run,confirmed:false)
            }
        }
        throw DeskError("本次已观察 18 轮，任务仍未核实完成。请重新说明剩余目标。")
    }

    private func dispatch(_ action: ComputerAction, _ view: ComputerView, _ run: Run, confirmed: Bool) async throws -> ComputerView? {
        guard !run.guideOnly else { throw DeskError("只引导模式禁止执行操作。") }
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
            if run.sequence != nil { throw ComputerStale() }
            run.uncertain = previous
            try retry(run,"窗口变化，已放弃旧动作。请重新定位。")
            return nil
        }
        try check(run)
        try await Task.sleep(for:.milliseconds(300))
        let after = try await desktop.agentView(pid:run.pid)
        try check(run)
        // An ambiguous action must keep its in-flight marker, including after cancellation.
        if run.sequence != nil {
            guard view.windowID == after.windowID else { throw ComputerStale() }
            if effect == nil, view.labels == after.labels, view.windowTitle == after.windowTitle {
                throw DeskError("未观察到控件或窗口标题变化，已停止，避免重复执行。")
            }
        }
        if let effect {
            run.history.append(description + "，" + effect)
            run.uncertain = nil
        } else {
            if case .type = action { throw DeskError("输入已发出，未确认文字，已暂停以避免重复输入。") }
            guard view.labels != after.labels || view.jpeg != after.jpeg || view.windowTitle != after.windowTitle else {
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
