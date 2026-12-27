import AppKit

extension DeskApp {
    func checkComputer() async {
        do {
            let args = CommandLine.arguments
            switch args[1] {
            case "--check-computer-access", "--check-computer-status":
                if args[1].hasSuffix("access") {
                    if !AXIsProcessTrusted() { state.permission() }
                    if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
                }
                print("accessibility=\(AXIsProcessTrusted()) screen=\(CGPreflightScreenCaptureAccess())")
            case "--check-computer":
                try await checkTaskInput()
            case "--check-computer-lab", "--check-computer-events":
                try await checkLab(pad:args.contains("--pad"),events:args[1].hasSuffix("events"))
            default: throw DeskError("未知的测试模式")
            }
            print("PASS")
            state.quit()
        } catch {
            state.shutdown()
            print("CHECK FAILED",error.localizedDescription)
            exit(1)
        }
    }

    private func checkTaskInput() async throws {
        for bad in ["", "open", "type", "click #0","click #2","click 0 1001","click #1\ndone X",
                    "click #1 #1","drag #1","scroll #1 0","wait 2","key cmd+r cmd+t","key cmd+q","done"] {
            if (try? ComputerAction.parse(bad,count:1)) != nil { throw DeskError("接受了无效动作 " + bad) }
        }
        guard try ComputerAction.parse("drag #1 200 600",count:1) == .drag(.id(1),.point(200,600)),
              try ComputerAction.parse("scroll 300 900 -120",count:0) == .scroll(.point(300,900),-120),
              try ComputerAction.parse("type 一 二",count:0) == .type("一 二"),
              Voice.changedGoal("改成，打开计算器。") == "打开计算器", Voice.changedGoal("把标题改成蓝色") == nil,
              Voice.isStop("停一下！"), ComputerAction.direct("按下 Command+F") == .key("cmd+f"),
              ComputerAction.direct("向下滚动一页") == .key("pagedown"),
              ComputerAction.direct("按下 Command+Q") == nil else { throw DeskError("动作协议或打断词错误") }
        let button = ComputerControl(title:"显示选项",role:"AXButton",canPressByName:true)
        let other = ComputerControl(title:"显示选项卡",role:"AXButton",canPressByName:true)
        let disabled = ComputerControl(title:button.title,role:"AXButton",canPressByName:false)
        let conflict = ComputerControl(title:button.title,role:"AXLink",canPressByName:true)
        let click = "点击「显示选项」"
        guard try ComputerAction.namedClick(click,in:[other,button],complete:true) == .click(.id(2)),
              try ComputerAction.namedClick("点击显示选项",in:[button],complete:true) == .click(.id(1)),
              try ComputerAction.namedClick(click,in:[other],complete:true) == nil,
              try ComputerAction.namedClick(click + "，再点击「选择蓝色」",in:[button],complete:true) == nil,
              try ComputerAction.namedClick(click + "，直到看到「请选择」",in:[button],complete:true) == nil,
              try ComputerAction.namedClick("按下 Command+F",in:[button],complete:true) == nil else {
            throw DeskError("按钮名称或单步目标识别错误")
        }
        for (controls,complete) in [([button,button],true),([button,disabled],true),([disabled],true),
                                    ([button,conflict],true),([conflict],true),([button],false)] {
            do { _ = try ComputerAction.namedClick(click,in:controls,complete:complete) }
            catch is DeskError { continue }
            throw DeskError("未阻止重名、不可用或类型冲突的控件")
        }
        let publish = ["立即发布最新一篇", "请把下载目录下最新的一篇博客立即发布到小红书。", "现在把最新的1篇笔记发送到小红书"]
        let ignore = ["不要立即发布最新一篇", "明天发布最新一篇", "如何立即发布最新一篇？", "立即发布最新一篇到微博", "打开小红书"]
        guard publish.allSatisfy(Intent.requestsLatestPost), !ignore.contains(where: Intent.requestsLatestPost) else {
            throw DeskError("小红书最新笔记口令识别错误")
        }
        state.toggleComputerMode()
        state.target = "练习窗口"
        try await save("task-home")
        state.example("点开颜色选项，选择蓝色")
        guard state.phase == .review else { throw DeskError("缺少任务预览") }
        state.stop()
        state.confirm()
        guard state.canResumeComputer else { throw DeskError("取消后仍执行或丢失进度") }
        state.resumeComputer()
        guard state.phase == .review, state.message.contains("选择蓝色") else { throw DeskError("恢复未重新确认") }
        state.receiveVoice(Data(),hint:"打开计算器")
        guard state.phase == .review, state.message.contains("打开计算器") else { throw DeskError("新目标未生效") }
        state.receiveVoice(Data(),hint:"暂停")
        guard state.canResumeComputer else { throw DeskError("未响应语音打断") }
        state.clear()
        guard !state.canResumeComputer else { throw DeskError("清除后残留任务") }
        state.toggleComputerMode()
        state.example("用 Chrome 打开 Google")
        guard state.phase == .review, state.message.contains("Google") else { throw DeskError("原单步入口失效") }
        state.stop()
        print("protocol, typed goal, transcript, pause, resume, clear, original preview OK")
    }

    private func checkLab(pad: Bool, events: Bool) async throws {
        guard let lab = NSWorkspace.shared.frontmostApplication,
              lab.bundleIdentifier == "com.apxel.Live.Lab", lab.executableURL?.lastPathComponent == "ApxelLab" else {
            throw DeskError("请切到 ApxelLab 练习窗口")
        }
        let pid = lab.processIdentifier
        let surface = Desktop()
        let initial = try await surface.agentView(pid:pid)
        guard initial.windowTitle == "Apxel 练习" else { throw DeskError("请重新启动练习窗口") }
        if events {
            if pad { try await checkEvents(surface,initial) }
            else {
                let input = ComputerAction.type("Apxel 本地输入")
                guard try surface.agentNeedsReview(input,in:initial),
                      try await surface.agentPerform(input,in:initial,confirmed:true) != nil else {
                    throw DeskError("输入结果未核实")
                }
                print("AX field value verified")
            }
            return
        }
        let result = pad ? "已点中红圆" : "已选蓝色"
        let task = pad ? "点击红色圆形的中心" : "点击「显示选项」，再点击「选择蓝色」"
        state.frontChanged(lab)
        state.toggleComputerMode()
        state.example(task + "，直到看到「\(result)」")
        guard state.phase == .review, lab.isActive else { throw DeskError("练习窗口未就绪") }
        state.confirm()
        var last = "", approved = 0
        for _ in 0..<1600 {
            try await Task.sleep(for:.milliseconds(100))
            guard lab.isActive else { throw DeskError("已切换到别的应用") }
            if last != state.message {
                last = state.message
                print(state.phase,state.title,last)
                fflush(stdout)
            }
            switch state.phase {
            case .executing: continue
            case .review:
                guard state.voicePreview != nil, state.message.hasPrefix("Apxel 练习\n点击位置 ("),
                      approved < (pad ? 1 : 2) else { throw DeskError("练习中出现了意料之外的请求") }
                approved += 1
                state.confirm()
            case .idle:
                let final = try await surface.agentView(pid:pid)
                guard (pad ? final.windowTitle == result : final.labels.contains(where: { $0.contains(result) })),
                      state.message.contains(result) else { throw DeskError("界面未出现预期结果") }
                print("lab verified pid=\(pid) approvedCoordinates=\(approved)",result)
                return
            default: throw DeskError(state.message)
            }
        }
        throw DeskError("练习超时")
    }

    private func checkEvents(_ surface: Desktop, _ start: ComputerView) async throws {
        let red = ComputerTarget.point(784,704)
        let steps: [(ComputerAction,String)] = [(.key("pagedown"),"向下翻页"),(.scroll(red,80),"已滚动"),
            (.doubleClick(red),"已双击红圆"),(.drag(red,.point(396,450)),"已拖至蓝块")]
        var view = start
        for (action,title) in steps {
            _ = try await surface.agentPerform(action,in:view,confirmed:true)
            try await Task.sleep(for:.milliseconds(350))
            view = try await surface.agentView(pid:start.pid)
            guard view.windowTitle == title else { throw DeskError("未观察到" + title) }
            print(title)
        }
        do {
            _ = try await surface.agentPerform(.click(red),in:start,confirmed:true)
            throw DeskError("旧截图未失效")
        } catch is ComputerStale { print("rejected stale click") }
    }
}
