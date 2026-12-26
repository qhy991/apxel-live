import AppKit

struct ComputerView {
    let windowTitle: String
    let labels: [String]
    let jpeg: Data
}

@MainActor final class Desktop {
    let lab = Lab()
    var actions = 0
    var buttons: [NSButton] {
        lab.window.contentView!.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
    }

    func agentView(pid: pid_t) async throws -> ComputerView {
        let view = lab.window.contentView!
        let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let frame = bitmap.representation(using:.jpeg,properties:[.compressionFactor:0.86])!
        let labels = view is Pad ? [] : buttons.map { "按钮 " + $0.title } + ["文本 " + lab.status.stringValue]
        return ComputerView(windowTitle:lab.window.title,labels:labels,jpeg:frame)
    }

    func agentNeedsReview(_ action:ComputerAction,in view:ComputerView) throws -> Bool {
        if case .click(.id(let n)) = action, n <= buttons.count { return false }
        if case .click(.point) = action { return true }
        throw DeskError("练习只支持点击")
    }

    func agentPerform(_ action:ComputerAction,in view:ComputerView,confirmed:Bool) async throws -> String? {
        actions += 1
        switch action {
        case .click(.id(let i)) where i <= buttons.count:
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
                try await exercise(brain,pad:false)
                try await exercise(brain,pad:true)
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

    @MainActor static func exercise(_ brain: Inference,pad: Bool) async throws {
        let desktop = Desktop()
        desktop.lab.configure(pad:pad)
        let agent = ComputerAgent(desktop:desktop,brain:brain)
        let expected = pad ? "已点中红圆" : "已选蓝色"
        let goal = pad ? "点击红色圆形的中心" : "点击「显示选项」，再点击「选择蓝色」"
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { throw DeskError("需要本机桌面会话") }
        var result: String?
        var planning = false
        agent.event = { event in
            switch event {
            case .status(_,let text):
                planning = text.contains("MiniCPM-o")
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
