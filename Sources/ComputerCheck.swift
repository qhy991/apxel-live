import AppKit
import AVFoundation
import Speech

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
            case "--check-computer-voice-status", "--check-computer-voice-access":
                if args[1].hasSuffix("access") {
                    if AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
                        _ = await AVCaptureDevice.requestAccess(for:.audio)
                    }
                    if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                        _ = await withCheckedContinuation { reply in
                            SFSpeechRecognizer.requestAuthorization { reply.resume(returning:$0) }
                        }
                    }
                }
                let mic = AVCaptureDevice.authorizationStatus(for:.audio)
                let speech = SFSpeechRecognizer.authorizationStatus()
                print("microphone=\(mic == .authorized) speech=\(speech == .authorized) micStatus=\(mic.rawValue) speechStatus=\(speech.rawValue)")
            case "--check-computer-native-audio":
                try await checkNativeAudio()
            case "--check-computer-native":
                try await checkNativePanel()
            case "--check-computer-dialogue":
                try await checkDialogue()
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

    // Exercise the bundled process against a synthetic greeting. No audio device or desktop action.
    private func checkNativeAudio() async throws {
        guard let file = Bundle.main.url(forResource:"duplex-ref",withExtension:"wav") else {
            throw DeskError("没有打包测试音频。")
        }
        let audio = try AVAudioFile(forReading:file,commonFormat:.pcmFormatInt16,interleaved:false)
        guard audio.processingFormat.sampleRate == 16000, audio.processingFormat.channelCount == 1,
              (1...16000).contains(audio.length),
              let input = AVAudioPCMBuffer(pcmFormat:audio.processingFormat,frameCapacity:16000) else {
            throw DeskError("测试音频格式不匹配。")
        }
        try audio.read(into:input)
        let silence = Data(count:32000)
        var greeting = silence
        let length = Int(input.frameLength)*2
        greeting.replaceSubrange(0..<length,with:UnsafeRawBufferPointer(start:input.int16ChannelData![0],count:length))
        let engine = DuplexWorker()
        defer { engine.stop() }
        let start = ContinuousClock.now
        try await engine.start()
        print("5.5 native ready",start.duration(to:.now))
        var spoken = false
        for index in 0..<6 {
            let reply = try await engine.send(index == 0 ? greeting : silence)
            let h = reply.header
            print("unit",index+1,h.event,h.ms ?? -1,"ms",h.samples,"samples")
            if index == 0 && h.event != "listen" { throw DeskError("未先进入聆听状态。") }
            if h.event == "speak", !(h.text ?? "").isEmpty { spoken = true }
            if spoken, !reply.pcm.isEmpty {
                let buffer = try NativePCM.playback(reply.pcm)
                let samples = UnsafeBufferPointer(start:buffer.floatChannelData![0],count:Int(buffer.frameLength))
                guard samples.contains(where:{ abs($0) > 0.001 }) else { continue }
                try await engine.cut()
                let next = try await engine.send(silence)
                guard next.header.event == "listen", next.pcm.isEmpty else { throw DeskError("打断后残留上轮语音。") }
                print("Native SPEAK, non-silent 24 kHz, cut and LISTEN OK")
                return
            }
        }
        throw DeskError("未收到完整的模型文字和非静音波形。")
    }

    private func checkNativePanel() async throws {
        state.toggleComputerMode()
        guard state.miniProfile == .v55 else { throw DeskError("请选择 5.5。") }
        try await save("native-entry")
        state.prompt = "保留草稿"
        guard state.prepareNative() == nil else { throw DeskError("原生会话覆盖了用户草稿。") }
        state.prompt = ""
        guard let session = state.prepareNative(), !session.active, !state.canSelectProfile,
              state.prepareDialogue() == nil, state.prepareNative() == nil else {
            throw DeskError("原生会话互斥检查失败。")
        }
        try await save("native-loading")
        state.draftNativeAnswer()
        guard state.native === session, state.prompt.isEmpty else { throw DeskError("未完成的回答被转为指令。") }
        state.hide()
        guard state.native == nil, !session.active, state.canSelectProfile else {
            throw DeskError("隐藏后未释放原生会话。")
        }
        state.example("打开Safari，然后按下Command+F，再输入「MiniCPM」")
        guard state.phase == .review, state.message.contains("共 3 步"), state.prepareNative() == nil else {
            throw DeskError("未保留三步预览。")
        }
        try await save("sequence-review")
        state.stop()
        guard state.canResumeComputer, state.prepareNative() == nil else { throw DeskError("原生会话抢占了暂停任务。") }
        print("Native panel, draft isolation, hide and compound preview OK (no audio device)")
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
        state.example("打开计算器")
        let oldReview = state.reviewID
        state.example("打开日历")
        state.confirm(review:oldReview)
        guard state.phase == .review, state.title == "打开日历" else { throw DeskError("旧确认应用到了新目标。") }
        state.stop()
        for (command, target) in [("请帮我打开计算器。", LaunchTarget.calculator),
                                  ("用 Chrome 打开 Google", .google), ("打开 Google Chrome", .chrome)] {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier:target.bundleID) != nil else { continue }
            state.example(command)
            guard state.phase == .review, state.reviewLabel == "确认执行", state.title == "打开" + target.name,
                  state.message.contains("本机指令"), state.message.contains("https://www.google.com") == (target == .google)
            else { throw DeskError("明确的启动指令没有生成正确预览。") }
            state.stop()
            state.confirm()
            guard state.phase == .idle else { throw DeskError("取消启动后仍有操作。") }
        }
        for command in ["打开计算器，然后点击7", "不要打开计算器", "怎么打开计算器？"] {
            state.example(command)
            guard state.phase == .review, state.reviewLabel == "本机推理" else {
                throw DeskError("组合指令、否定句或提问误走了直接启动路径。")
            }
            state.stop()
        }
        state.receiveVoice(Data([0, 0]),hint:"打开计算器")
        guard state.phase == .review, state.reviewLabel == "本机推理", state.voicePreview != nil else {
            throw DeskError("直接语音绕过模型确认。")
        }
        state.stop()
        print("protocol, pause, resume, launch preview, cancellation, compound commands and local audio routing OK")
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

extension DeskApp {
    private func checkDialogue() async throws {
        guard CalculatorSidebar("打开计算器，显示边栏")?.opensCalculator == true,
              CalculatorSidebar("隐藏侧边栏")?.button == "隐藏边栏",
              CalculatorSidebar("帮我打开计算器然后显示边栏。")?.button == "显示边栏",
              CalculatorSidebar("不要隐藏边栏") == nil, CalculatorSidebar("打开计算器，显示边栏再点删除") == nil else {
            throw DeskError("计算器目标范围错误。")
        }
        let instruction = "准备打开计算器。请核对目标，听完后再确认。"
        guard !LocalSpeech.permitsOverlap("确认执行",prompt:instruction,interruption:true),
              !LocalSpeech.permitsOverlap(instruction,prompt:instruction,interruption:true),
              LocalSpeech.permitsOverlap("改成打开日历",prompt:instruction,interruption:true),
              SpokenTask("不要确认执行") != .approve,
              SpokenTask("确认执行吗？") != .approve,
              SpokenTask("等一下，改成打开日历。") == .revise("打开日历") else {
            throw DeskError("朗读回声或确认口令过滤失败。")
        }
        let prior = ScreenAnswer(pid:1,window:2,question:"哪个颜色",answer:"蓝色")
        guard try ScreenAnswer.prompt("追问，刚才呢", previous:prior,pid:1,window:2).contains("蓝色"),
              (try? ScreenAnswer.prompt("追问，刚才呢",previous:prior,pid:1,window:9)) == nil,
              (try? ScreenAnswer.prompt("追问，刚才呢",previous:prior,pid:2,window:2)) == nil,
              try !ScreenAnswer.prompt("问屏幕，什么颜色",previous:prior,pid:1,window:2).contains("蓝色")
        else { throw DeskError("屏幕上下文串到了其他窗口。") }

        state.toggleComputerMode()
        guard let dialogue = state.prepareDialogue(), !dialogue.listening else { throw DeskError("离线演练不应开启麦克风。") }
        func heard(_ text: String) {
            dialogue.beginTurn()
            dialogue.receive(text,final:true)
        }
        dialogue.beginTurn()
        dialogue.receive("打开日历",final:false)
        guard state.phase == .idle else { throw DeskError("部分听写提前提交了目标。") }
        dialogue.receive("打开计算器",final:true)
        guard state.canConfirmByVoice, state.message.contains("打开计算器") else { throw DeskError("初始目标缺少预览。") }
        let old = state.reviewID
        dialogue.beginTurn()
        dialogue.receive("改成",final:false)
        guard state.canResumeComputer, !state.canConfirmByVoice else { throw DeskError("改口未及时暂停。") }
        dialogue.receive("改成打开日历",final:true)
        state.confirm(review:old)
        guard state.canConfirmByVoice, state.message.contains("打开日历") else { throw DeskError("旧确认生效。") }
        dialogue.beginTurn()
        state.example("打开备忘录")
        dialogue.receive("确认执行",final:true)
        guard state.canConfirmByVoice, state.message.contains("打开备忘录") else { throw DeskError("上一轮听写触发了新任务。") }
        heard("停一下")
        heard("继续")
        guard state.canConfirmByVoice, state.message.contains("打开备忘录") else { throw DeskError("恢复没有重新确认。") }
        try await save("dialogue-review")
        heard("取消任务")
        heard("立即发布最新一篇")
        heard("确认执行")
        guard !state.canConfirmByVoice, state.reviewLabel == "进入发布预览", state.post == nil,
              state.phase == .review else { throw DeskError("电脑口令进入了发布流程。") }
        heard("取消")
        guard !state.canResumeComputer, state.post == nil, state.phase == .idle else { throw DeskError("取消后残留任务或进入发布。") }
        heard("结束对话")
        heard("打开计算器")
        guard state.dialogue == nil, !dialogue.listening, state.phase == .idle else { throw DeskError("结束后仍接受听写。") }
        guard state.prepareDialogue() != nil else { throw DeskError("未能重新开始。") }
        state.hide()
        guard state.dialogue == nil else { throw DeskError("隐藏后仍在监听。") }
        print("dialogue: echo, preview identity, change, pause, resume, cancel, isolation, late callback and hide OK")
        print("selected voice",LocalSpeech.utterance("你好").voice?.identifier ?? "default")
    }
}
