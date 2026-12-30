import AppKit

struct ComputerView {
    let pid: pid_t
    let windowID: CGWindowID
    let windowTitle: String
    let labels: [String]
    let controls: [ComputerControl]
    let controlsComplete = true
    let jpeg: Data
}

@MainActor final class Desktop {
    let lab = Lab()
    var actions = 0
    var buttons: [NSButton] {
        lab.window.contentView!.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
    }

    static func blocked(_ identity: String, subrole: String) -> Bool {
        !subrole.isEmpty || !["显示选项", "选择蓝色"].contains(identity)
    }

    func setCalculatorSidebar(_ goal: CalculatorSidebar, pid: pid_t) async throws -> String {
        throw DeskError("练习窗口不支持计算器边栏")
    }

    func agentView(pid: pid_t) async throws -> ComputerView {
        let view = lab.window.contentView!
        let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let frame = bitmap.representation(using:.jpeg,properties:[.compressionFactor:0.86])!
        let labels = view is Pad ? [] : buttons.map { "按钮 " + $0.title } + ["文本 " + lab.status.stringValue]
        let controls = buttons.map { ComputerControl(title:$0.title,role:"AXButton",canPressByName:$0.isEnabled) }
        return ComputerView(pid:pid,windowID:CGWindowID(truncatingIfNeeded:lab.window.windowNumber),
                            windowTitle:lab.window.title,labels:labels,controls:controls,jpeg:frame)
    }

    func agentNeedsReview(_ action:ComputerAction,in view:ComputerView) throws -> Bool {
        if case .click(.id(let n)) = action, n <= buttons.count { return false }
        if case .click(.point) = action { return true }
        throw DeskError("练习只支持点击")
    }

    func agentPerform(_ action:ComputerAction,in view:ComputerView,confirmed:Bool,requireUniqueButton:Bool) async throws -> String? {
        actions += 1
        switch action {
        case .click(.id(let i)) where i <= buttons.count:
            if requireUniqueButton {
                let title = view.controls[i-1].title
                guard buttons[i-1].isEnabled, buttons[i-1].title == title,
                      buttons.filter({ $0.title == title }).count == 1 else { throw ComputerStale() }
            }
            buttons[i-1].performClick(nil)
        case .click(let target) where confirmed:
            let pad = lab.window.contentView!
            let p = try target.location(in:pad.bounds,controls:[])
            let location = CGPoint(x:p.x,y:pad.bounds.height-p.y)
            let e = NSEvent.mouseEvent(with:.leftMouseDown, location:location, modifierFlags:[],
                timestamp:0, windowNumber:lab.window.windowNumber, context:nil, eventNumber:1, clickCount:1, pressure:1)!
            guard let hit = pad.hitTest(location) else { throw DeskError("落点在练习画板外") }
            hit.mouseDown(with:e)
            if let pad = pad as? Pad, !pad.hit { throw DeskError("未点中红圆") }
        default: throw DeskError("意外的动作")
        }
        return nil
    }
}

@main struct Practice {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            let brain = Inference()
            do {
                try await checkButton(brain,.single)
                try await checkButton(brain,.interrupt)
                try await checkButton(brain,.ordered)
                if !CommandLine.arguments.contains("--buttons-only") {
                    try await checkGrounding()
                    try await exercise(brain,pad:false)
                    try await exercise(brain,pad:true)
                }
                brain.cancel()
                print("PASS in-process AppKit")
                exit(0)
            } catch {
                brain.cancel()
                print("FAIL",error.localizedDescription)
                exit(1)
            }
        }
        app.run()
    }

    enum ButtonCheck: String {
        case single = "点击「显示选项」"
        case interrupt = "点击显示选项"
        case ordered = "点击「显示选项」，再点击「选择蓝色」，直到看到「已选蓝色」"
    }

    @MainActor static func checkButton(_ brain: Inference, _ check: ButtonCheck) async throws {
        let desktop = Desktop()
        desktop.lab.configure(pad:false)
        let agent = ComputerAgent(desktop:desktop,brain:brain)
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { throw DeskError("需要本机桌面会话") }
        var reviews = 0
        var evidence: String?
        var result: String?
        agent.event = { event in
            switch event {
            case .review: reviews += 1
            case .status(_,_,true):
                agent.pause()
                result = "意外进入模型规划"
            case .finished(_,let text): evidence = text; result = "ok"
            case .failed(let error), .question(let error): result = error
            default: break
            }
        }
        defer { agent.event = nil; agent.clear() }
        agent.start(check.rawValue,pid:pid)
        guard reviews == 1, desktop.actions == 0, desktop.lab.blue.isHidden else { throw DeskError("未先预览按钮任务") }
        agent.confirm()
        if check == .interrupt {
            for _ in 0..<100 where result == nil && desktop.actions == 0 { try await Task.sleep(for:.milliseconds(10)) }
            guard result == nil, !desktop.lab.blue.isHidden else { throw DeskError(result ?? "未能在点击后暂停") }
            agent.pause()
            agent.resume(pid:pid)
            agent.confirm()
            guard !agent.active, !agent.resumable, reviews == 1, desktop.actions == 1 else {
                throw DeskError("暂停后重复执行了未核对的按钮操作")
            }
            print("verified interruption before readback, no replay")
            return
        }
        for _ in 0..<100 where result == nil { try await Task.sleep(for:.milliseconds(50)) }
        if check == .ordered {
            guard result == "ok", reviews == 1, desktop.actions == 2, desktop.lab.blue.isHidden,
                  evidence == "已选蓝色", desktop.lab.status.stringValue == evidence else {
                throw DeskError(result == "ok" ? "未核对蓝色" : result ?? "顺序按钮任务未完成")
            }
            print("verified ordered buttons, one approval, two actions, observed 已选蓝色, zero planning")
            return
        }
        guard result == "ok", reviews == 1, desktop.actions == 1, !desktop.lab.blue.isHidden,
              desktop.lab.status.stringValue == "请选择" else { throw DeskError(result ?? "单步按钮任务未完成") }
        print("verified named button, one approval, one action, visible 选择蓝色, zero planning")
    }

    @MainActor static func checkGrounding() async throws {
        let desktop = Desktop()
        desktop.lab.configure(pad:true)
        let frame = try await desktop.agentView(pid:0)
        func area(_ jpeg: Data) -> Int {
            let rep = NSBitmapImageRep(data:jpeg)!
            return rep.pixelsWide * rep.pixelsHigh
        }
        let full = try VisualGrounding(jpeg:frame.jpeg,labels:[],goal:nil,checkingResult:true)
        let compact = try VisualGrounding(jpeg:frame.jpeg,labels:[],goal:"点击红色圆形",checkingResult:true)
        guard area(full.jpeg) == area(frame.jpeg), area(compact.jpeg) <= 448*448,
              compact.labels.count == 2, compact.labels == full.labels else { throw DeskError("图标缩放策略出错") }
        for i in 1...2 {
            let action = ComputerAction.click(.id(i))
            guard full.resolve(action) == compact.resolve(action) else { throw DeskError("缩放改变了实际落点") }
        }
        let controls = Desktop()
        controls.lab.configure(pad:false)
        let ui = try await controls.agentView(pid:0)
        let task = "点击「显示选项」"
        let named = try VisualGrounding(jpeg:ui.jpeg,labels:ui.labels,goal:task,checkingResult:true)
        let duplicate = try VisualGrounding(jpeg:ui.jpeg,labels:ui.labels + ui.labels,goal:task,checkingResult:true)
        guard named.recognizedText.contains("显示选项"), area(named.jpeg) <= 448*448,
              named.resolve(.click(.id(1))) == .click(.id(1)), named.resolve(.click(.id(2))) == nil,
              named.resolve(.key("return")) == nil, compact.resolve(.click(.point(1,1))) == nil,
              area(duplicate.jpeg) == area(ui.jpeg) else { throw DeskError("控件重名或文字核对错误") }
        print("verified OCR, ambiguous controls, full and compact coordinates")
    }

    @MainActor static func exercise(_ brain: Inference,pad: Bool) async throws {
        let desktop = Desktop()
        desktop.lab.configure(pad:pad)
        let agent = ComputerAgent(desktop:desktop,brain:brain)
        let expected = pad ? "已点中红圆" : "已选蓝色"
        let goal = pad ? "点击红色圆形的中心" : "先点击「显示选项」，再点击「选择蓝色」"
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { throw DeskError("需要本机桌面会话") }
        var result: String?
        var planning = false
        agent.event = { event in
            switch event {
            case .status(_,let text,let isPlanning):
                planning = isPlanning
                print(text)
            case .review:
                DispatchQueue.main.async { agent.confirm() }
            case .finished(_,let evidence): result = evidence
            case .failed(let error), .question(let error): result = error
            }
            fflush(stdout)
        }
        defer { agent.event = nil; agent.clear() }
        agent.start(goal + "，直到看到「\(expected)」",pid:pid)
        if !pad {
            for _ in 0..<600 where !planning && result == nil { try await Task.sleep(for:.milliseconds(100)) }
            guard planning else { throw DeskError(result ?? "未到达推理阶段") }
            try await Task.sleep(for:.milliseconds(240))
            agent.pause()
            agent.confirm()
            try await Task.sleep(for:.milliseconds(800))
            guard agent.resumable, result == nil, desktop.actions == 0 else { throw DeskError("暂停后仍有动作") }
            print("verified cancellation during inference, zero actions")
            agent.resume(pid:pid)
        }
        for _ in 0..<1200 where result == nil { try await Task.sleep(for:.milliseconds(100)) }
        guard result == expected, desktop.actions == (pad ? 1 : 2),
              (pad ? desktop.lab.window.title : desktop.lab.status.stringValue) == expected else {
            throw DeskError(result ?? "任务超时")
        }
        print("verified",expected,"actions",desktop.actions)
    }
}
