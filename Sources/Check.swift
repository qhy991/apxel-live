import AppKit

extension DeskApp {
    func save(_ name: String) async throws {
        try await Task.sleep(for:.milliseconds(180))
        size()
        host.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw DeskError("无法导出面板。") }
        host.cacheDisplay(in:host.bounds,to:bitmap)
        guard let data = bitmap.representation(using:.png,properties:[:]) else { throw DeskError("面板导出失败。") }
        try data.write(to:URL(fileURLWithPath:name+".png"),options:.atomic)
        print(name,host.bounds.size)
    }
    private func waitForResult() async throws {
        let deadline = ContinuousClock.now + .seconds(state.miniProfile.timeout + 5)
        while ContinuousClock.now < deadline {
            if [.idle,.review,.failed].contains(state.phase) { break }
            try await Task.sleep(for:.milliseconds(100))
        }
        guard state.phase == .idle || state.phase == .review else { throw DeskError(state.title + " " + state.message) }
    }
    private func checkMiniCPM() async throws {
        let goal = "我想算一算今天的开销，帮我打开适合做加减乘除的工具。"
        let options = Desk.launchActions
        for invalid in ["", "0", "1.0", "1\n2", "open 1", "-1", String(options.count+1)] {
            guard (try? MiniTask.number(invalid, count:options.count)) == nil else { throw DeskError("误接受无效编号") }
        }
        guard !state.localChat else { throw DeskError("模型配置错误") }
        print("goal",goal)
        state.example(goal)
        guard state.phase == .review, state.reviewLabel == "本机推理" else { throw DeskError("缺少本机推理确认") }
        print("options",options.map(\.label))
        try await save("mini-request")
        state.confirm()
        try await waitForResult()
        print("proposal",state.title,state.message)
        guard state.phase == .review, state.title == "打开计算器", state.reviewLabel == "确认执行" else {
            throw DeskError("模型未选择计算器，不进行任何操作。")
        }
        try await save("mini-choice")
        state.stop()
        state.confirm()
        guard state.phase == .idle else { throw DeskError("取消后仍有动作") }
        let reversed = Array(options.reversed())
        let shuffled = try MiniTask(goal:goal,app:"桌面",actions:reversed,intent:.chat)
        print("reordered",reversed.map(\.label))
        state.request(shuffled)
        state.confirm()
        try await waitForResult()
        print("reordered proposal",state.title,state.message)
        guard state.phase == .review, state.title == "打开计算器", state.reviewLabel == "确认执行" else {
            throw DeskError("模型换序后选择错误，不执行。")
        }
        state.confirm()
        try await waitForResult()
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        print("frontmost",front ?? "nil",state.message)
        guard front == "com.apple.calculator" else { throw DeskError("未在前台检测到计算器。") }
        try await save("mini-result")
    }

    private func checkVoice(_ fixtures: URL) async throws {
        func record(_ name: String, _ hint: String) throws {
            let data = try Data(contentsOf: fixtures.appendingPathComponent(name + ".wav"))
            state.receiveVoice(data, hint: hint)
            guard state.phase == .review, state.reviewLabel == "本机推理", state.voicePreview != nil else {
                throw DeskError("未生成录音和操作预览。\(state.message)")
            }
        }
        func choose(_ expected: String) async throws {
            let clock = ContinuousClock()
            let elapsed = try await clock.measure {
                state.confirm()
                try await waitForResult()
            }
            print("roundtrip", elapsed, "choice", state.title, state.message)
            guard state.phase == .review, state.title == expected, state.reviewLabel == "确认执行" else {
                throw DeskError("语音选择错误，未执行。")
            }
        }
        try record("calc", "请帮我打开计算器。")
        try await save("voice-request")
        try await choose("打开计算器")
        try await save("voice-choice")
        state.confirm()
        try await waitForResult()
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        print("frontmost", front ?? "nil", state.message)
        guard front == "com.apple.calculator" else { throw DeskError("计算器不在前台。") }

        // Deliberately put Calendar at a different index in the attached picture.
        let other = ["访达","日历","文本编辑","计算器","备忘录","地图"].map { "打开 " + $0 }
        let conflicting = try ActionCard.jpeg(labels:other,app:"请根据语音只回答操作编号，无法完成答0")
        guard let image = NSImage(data:conflicting) else { throw DeskError("无法生成测试画面。") }
        state.context = image
        try record("calendar", "帮我打开日历。")
        guard state.context == nil, state.message.contains("包含当前选定的画面") else { throw DeskError("画面没有冻结。") }
        try await save("voice-frame")
        try await choose("打开日历")
        state.stop()
        state.confirm()
        guard state.phase == .idle, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == front else {
            throw DeskError("取消后仍有操作。")
        }
        let stop = try Data(contentsOf: fixtures.appendingPathComponent("stop.wav"))
        state.request(try MiniTask(goal:"", app:"桌面", actions:Desk.launchActions, intent:.chat, audio:stop))
        state.confirm()
        try await waitForResult()
        print("cancel",state.title,state.message)
        guard state.phase == .idle, state.title == "没有执行操作" else { throw DeskError("未拒绝取消指令。") }

        let goal = "打开计算器帮我算一下 128×36再把结果告诉我。"
        guard let calculation = Calculation(goal), calculation.answer == "4608",
              calculation.keys == ["1","2","8","×","3","6","="] else { throw DeskError("算式解析失败。") }
        try record("product",goal)
        try await choose("在计算器中输入 128 × 36")
        try await save("voice-product")
        state.stop()
    }

    private func checkLive(_ fixtures: URL) async throws {
        print("hold shortcut registered", state.holdShortcutAvailable, state.shortcutWarning ?? "")
        try await save("live-welcome")
        guard case .open(.google, nil) = Intent.parse("打开 Chrome，然后进入 Google"),
              case .open(.google, nil) = Intent.parse("用 Chrome 打开 Google"),
              case .open(.chrome, nil) = Intent.parse("打开 Google Chrome") else {
            throw DeskError("未区分浏览器和网页。")
        }
        state.beginHold()
        guard state.recordingByHold else { throw DeskError("按住快捷键没有进入录音状态。") }
        state.stop()
        state.endHold()
        guard state.phase == .idle, !state.recordingByHold else { throw DeskError("取消后仍处理了松键。") }
        let chrome = try Data(contentsOf: fixtures.appendingPathComponent("chrome.wav"))
        let google = try Data(contentsOf: fixtures.appendingPathComponent("google.wav"))
        let original = "请打开谷歌浏览器。"
        state.receiveVoice(chrome, hint: original)
        guard state.phase == .review, state.reviewLabel == "本机推理" else { throw DeskError("录音预览缺失。") }
        state.confirm()
        try await Task.sleep(for: .milliseconds(600))
        guard state.phase == .thinking else { throw DeskError("未进入本机推理。") }
        state.example("用 Chrome 打开 Google")
        try await Task.sleep(for: .milliseconds(500))
        guard state.phase == .review, state.interruptedCommand == original, state.message.contains("Google") else {
            throw DeskError("未能用新指令替换推理任务。")
        }
        try await save("live-interrupt")
        state.recallCommand()
        state.confirm()
        guard state.prompt == original, state.phase == .review else { throw DeskError("取回指令时触发了操作。") }
        state.clear()
        for (clip, hint, target) in [(chrome, original, LaunchTarget.chrome), (google, "请帮我打开 Google。", .google)] {
            let elapsed = try await ContinuousClock().measure {
                state.receiveVoice(clip, hint: hint, finish: .release)
                guard state.phase == .thinking else { throw DeskError("松键没有触发推理。") }
                try await waitForResult()
            }
            print("release to review", elapsed, state.title, state.message)
            guard state.phase == .review, state.reviewLabel == "确认执行", state.title == "打开" + target.name,
                  state.message.contains("https://www.google.com/") == (target == .google) else {
                throw DeskError("目标或执行确认不符。")
            }
            if target == .google { try await save("live-google") }
            state.stop()
            state.confirm()
            guard state.phase == .idle else { throw DeskError("取消后仍允许执行。") }
        }
    }

    private func checkCalculatorControls(_ fixtures: URL? = nil) async throws {
        guard state.access else { throw DeskError("Apxel Live 尚无辅助功能授权，未操作窗口。") }
        let calculator = "com.apple.calculator"
        func approve(_ title: String, original: NSRunningApplication? = nil, interrupt: NSRunningApplication? = nil) async throws {
            guard state.phase == .review, state.reviewLabel == "本机推理" else {
                throw DeskError("未准备好推理请求。\(state.message)")
            }
            state.confirm()
            if let interrupt {
                // Inject the notification without bringing another app to the front.
                state.frontChanged(interrupt)
                state.retarget()
                guard state.phase == .thinking else { throw DeskError("失焦中断了按钮识别。") }
            }
            try await waitForResult()
            if interrupt != nil || state.needsRecheck {
                guard let original, !original.isTerminated, original.bundleIdentifier == calculator,
                      state.needsRecheck, state.phase == .review, state.title == "已暂停 · " + title else {
                    throw DeskError("未在原计算器上得到预期的暂停预览。未点击。")
                }
                let oldReview = state.reviewID
                // Only this regression acts as the user returning to the original Calculator.
                if !original.isActive {
                    print("paused in background",state.title)
                    guard original.activate(options:[]) else { throw DeskError("无法切回原计算器。未点击。") }
                    for _ in 0..<30 where !original.isActive { try await Task.sleep(for:.milliseconds(50)) }
                    try await Task.sleep(for:.milliseconds(300))
                }
                guard original.isActive, NSWorkspace.shared.frontmostApplication == original,
                      state.needsRecheck, state.reviewID == oldReview else {
                    throw DeskError("原计算器未回到前台或预览已改变。未点击。")
                }
                // Activation can precede the focused window becoming readable.
                let deadline = ContinuousClock.now + .seconds(4)
                repeat {
                    state.confirm(review:oldReview)
                    if !state.needsRecheck || state.reviewID != oldReview || !original.isActive { break }
                    print("waiting for the original Calculator window",state.message)
                    try await Task.sleep(for:.milliseconds(250))
                } while ContinuousClock.now < deadline
                state.confirm(review:oldReview)
                guard state.reviewID != oldReview, state.phase == .review, !state.needsRecheck else {
                    throw DeskError("重新核对未生成独立的确认预览。\(state.message)")
                }
                print(interrupt != nil ? "simulated focus change" : "focus change",
                      "checked original button and ignored stale confirmation")
            }
            guard state.phase == .review, state.reviewLabel == "确认执行", state.title == title else {
                throw DeskError("与测试目标不符，已停止。\(state.title)")
            }
            print("proposal", state.title, state.message)
            state.confirm()
            try await waitForResult()
            print("readback", state.message)
        }
        if let fixtures {
            state.receiveVoice(try Data(contentsOf:fixtures.appendingPathComponent("calc.wav")),hint:"请帮我打开计算器。")
        } else {
            state.request(try MiniTask(goal:"打开计算器",app:"桌面",actions:Desk.launchActions,intent:.open(.calculator,nil)))
        }
        try await approve("打开计算器")
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == calculator else {
            throw DeskError("计算器不在前台。")
        }
        let reader = Desktop()
        func buttons() throws -> [DeskItem] {
            guard app.isActive else { throw DeskError("已切换应用。") }
            return try reader.observe(pid: app.processIdentifier).items.filter(\.canPress)
        }
        let toggle = ["显示边栏", "隐藏边栏"]
        func settledButtons() async throws -> [DeskItem] {
            let deadline = ContinuousClock.now + .seconds(4)
            repeat {
                try await Task.sleep(for:.milliseconds(250))
                do {
                    let controls = try buttons()
                    if controls.contains(where: { toggle.contains($0.title) }) { return controls }
                } catch is Desktop.WindowNotReady { continue }
            } while ContinuousClock.now < deadline
            throw DeskError("原计算器窗口仍不可读，已停止。")
        }
        let initial = try await settledButtons()
        print("buttons", initial.count, "seven", initial.contains { $0.title == "7" })
        guard let first = initial.first(where: { toggle.contains($0.title) })?.title,
              let second = toggle.first(where: { $0 != first }) else { throw DeskError("未发现计算器边栏开关。") }
        for (from, to) in [(first, second), (second, first)] {
            state.inspect()
            guard state.phase == .idle, app.isActive else { throw DeskError("无法读取计算器。") }
            let allowed = toggle + ["模式", "7", "8", "9", "百分比"]
            var actions = try buttons().filter { allowed.contains($0.title) }.map { MiniTask.Action.press($0) }
            if from == second { actions.reverse() }
            guard actions.count > 1, actions.contains(where: { $0.controlName == from }) else {
                throw DeskError("没有足够的计算器按钮可供比较。")
            }
            print("buttons", actions.map(\.label))
            let goal = "点击" + from
            let audio = try fixtures.map { try Data(contentsOf:$0.appendingPathComponent(from == "显示边栏" ? "bar.wav" : "close.wav")) }
            state.request(try MiniTask(goal:goal, app:"计算器", actions:actions, intent:Intent.parse(goal), audio:audio))
            let interrupt = fixtures != nil && from == first
                ? NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first : nil
            try await approve("点击「\(from)」", original:fixtures == nil ? nil : app, interrupt:interrupt)
            let live = try await settledButtons().filter { toggle.contains($0.title) }
            guard live.count == 1, live[0].title == to,
                  state.message.contains("「\(from)」变为「\(to)」") else {
                throw DeskError("边栏状态与浮窗回读未能同时核实。请先查看计算器，勿重复点击。")
            }
            print("verified", from, "->", to)
        }
    }

    private func checkPanel() async throws {
        let suite = "com.apxel.panel-check." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName:suite), let visible = NSScreen.main?.visibleFrame,
              !panel.isVisible else { throw DeskError("无法检查浮窗初始位置") }
        positions = defaults
        defer { defaults.removePersistentDomain(forName:suite) }
        panel.delegate = self
        panel.alphaValue = 0
        state.target = "练习窗口"
        size()
        panel.orderFrontRegardless()
        try await save("panel-expanded")
        func hitsHandle(_ x: CGFloat, _ y: CGFloat) -> Bool {
            host.hitTest(host.convert(NSPoint(x:x,y:y), to:host.superview)) is PanelDragArea.DragView
        }
        guard panel.frame.maxX == visible.maxX - 16, panel.frame.minY == visible.minY + 16,
              hitsHandle(85,35) else {
            throw DeskError("展开窗口未停靠在右下角或标题无法接收拖动")
        }
        state.toggleSize()
        try await save("panel-compact")
        guard hitsHandle(85,28), !hitsHandle(430,28) else {
            throw DeskError("收起后拖动区域与按钮冲突")
        }
        let position = NSPoint(x:visible.minX + 40, y:visible.minY + 24)
        panel.setFrameOrigin(position)
        try await Task.sleep(for:.milliseconds(100))
        state.toggleSize()
        try await Task.sleep(for:.milliseconds(180))
        guard visible.contains(panel.frame), panel.frame.minX == position.x else { throw DeskError("展开后超出屏幕") }
        state.toggleSize()
        try await Task.sleep(for:.milliseconds(180))
        guard panel.frame.origin == position else { throw DeskError("收起后位置漂移") }
        toggle()
        try await Task.sleep(for:.milliseconds(300))
        guard !panel.isVisible else { throw DeskError("收起后仍无法隐藏") }
        resetPosition()
        guard panel.isVisible, panel.frame.maxX == visible.maxX - 16 else { throw DeskError("未能复位") }
        guard let screen = panel.screen else { throw DeskError("无法确定浮窗所在屏幕") }
        let edge = panel.boundedOrigin(NSPoint(x:visible.maxX,y:visible.maxY),height:panel.frame.height,on:screen)
        guard visible.contains(NSRect(origin:edge,size:panel.frame.size)) else { throw DeskError("边缘拖动超出屏幕") }
        print("panel: both drag targets, resize, restore, hide, reset, edge bounds")
    }

    func check() async {
        do {
            print("AX permission",state.access)
            if CommandLine.arguments[1] == "--check-voice-post" {
                try await checkVoicePost()
            } else if CommandLine.arguments[1] == "--check-panel" {
                try await checkPanel()
            } else if CommandLine.arguments[1] == "--check-live" {
                guard CommandLine.arguments.count == 3 else { throw DeskError("缺少语音样本目录。") }
                try await checkLive(URL(fileURLWithPath:CommandLine.arguments[2]))
            } else if ["--check-voice", "--check-voice-ax"].contains(CommandLine.arguments[1]) {
                let args = CommandLine.arguments
                guard args.count == 3 || (args.count == 5 && args[3] == "-MiniCPMVersion" &&
                      args[4] == state.miniProfile.rawValue) else {
                    throw DeskError("请提供语音样本目录。可在目录后加 -MiniCPMVersion 5.5 或 4.5。")
                }
                print("profile",state.miniProfile.label)
                let fixtures = URL(fileURLWithPath:args[2])
                if args[1] == "--check-voice" { try await checkVoice(fixtures) }
                else { try await checkCalculatorControls(fixtures) }
            } else if CommandLine.arguments[1] == "--check-minicpm" {
                try await checkMiniCPM()
            } else if CommandLine.arguments[1] == "--check-minicpm-ax" {
                try await checkCalculatorControls()
            } else if CommandLine.arguments[1] == "--check-ocr" {
                state.localChat = true
                guard CommandLine.arguments.count == 3 else { throw DeskError("缺少本机测试图片") }
                state.context = try Screen.load(URL(fileURLWithPath:CommandLine.arguments[2]))
                state.example("找到文件总大小，回答数值和单位。")
                try await waitForResult()
                print("OCR response",state.message)
                try await save("ocr")
                guard state.message.contains("1.41") else { throw DeskError("未读出正确数值") }
            } else if CommandLine.arguments[1] == "--check-image" {
                guard CommandLine.arguments.count == 3 else { throw DeskError("缺少测试图片") }
                state.context = try Screen.load(URL(fileURLWithPath:CommandLine.arguments[2]))
                state.example("请看这张截图，紫色卡片上显示有几个文件？总大小是多少？请简短回答。")
                guard state.phase == .review, state.reviewLabel == "本机推理" else { throw DeskError("缺少本机看图确认") }
                print("看图确认",state.title,state.message)
                state.confirm()
                try await waitForResult()
                print("本机看图", state.message)
                guard state.message.contains("1.41") else { throw DeskError("未读出正确大小") }
                try await save("image")
            } else {
                try await save("welcome")
                state.localChat = true
                state.example("二十三加十九等于多少？只写阿拉伯数字。")
                try await waitForResult()
                print("本机",state.message)
                guard state.message.contains("42") else { throw DeskError("本机推理未通过") }
                try await save("answer")
                state.switchMode()
                state.example("打开计算器，然后点击7")
                guard state.phase == .review && state.message.contains("点击7") && state.reviewLabel == "本机推理" else {
                    throw DeskError("缺少模型推理前确认")
                }
                state.stop()
                state.confirm()
                guard state.phase == .idle else { throw DeskError("取消后仍有待执行操作") }
                state.clear()
                state.toggleSize()
                try await save("compact")
            }
            print("PASS")
            state.quit()
        } catch {
            print("CHECK FAILED",error.localizedDescription)
            state.stop()
            exit(1)
        }
    }
}

// Fixture-only. Never opens a microphone or creates a live publishing session.
extension DeskApp {
    private func checkVoicePost() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else { throw DeskError("缺少演练图文包。") }
        let audio = args.count > 3 && !args[3].hasPrefix("-") ? try Data(contentsOf:URL(fileURLWithPath:args[3])) : nil
        if let audio, !audio.starts(with:Data("RIFF".utf8)) { throw DeskError("需要 WAV 语音样本。") }
        state.beginPost(archive:URL(fileURLWithPath:args[2]),spoken:false,wav:audio)
        guard let session = state.post, session.rehearsal else { throw DeskError("演练未启动。") }
        func ready() async throws -> String {
            for _ in 0..<7200 {
                if let code = session.readyCode { return code }
                if session.phase == .ended || session.phase == .paused { throw DeskError(session.message) }
                try await Task.sleep(for:.milliseconds(150))
            }
            throw DeskError("演练超时。")
        }
        session.receive("等一下",final:true)
        guard session.phase == .paused else { throw DeskError("暂停未生效。") }
        session.receive("继续",final:true)
        let first = try await ready()
        print("reviewed first proposal",session.message)
        try await save("post-first")
        session.receive("确认发布" + first,final:false)
        session.input = "确认发布" + first
        session.sendInput()
        session.input = ""
        session.confirm(first)
        guard session.readyCode == nil, session.editable else { throw DeskError("部分转写触发了确认。") }
        session.receive("等一下，标题里加上 Mini CPM",final:true)
        let next = try await ready()
        guard first != next, session.preview?.preview.draft.title.contains("MiniCPM") == true else {
            throw DeskError("改题没有使旧确认失效。")
        }
        print("reviewed title",session.preview?.preview.draft.title ?? "",session.message)
        try await save("post-amended")
        session.receive("确认发布" + first,final:true)
        guard session.readyCode == next else { throw DeskError("旧确认被错误接受。") }
        session.receive("确认发布" + next,final:true)
        guard session.phase == .ended, session.message.contains("演练完成") else { throw DeskError("未核对到演练结果。") }
        session.close()
        guard state.post == nil else { throw DeskError("会话未释放。") }
        print("rehearsal: pause, resume, title change, stale & partial rejection, current consent, no submission")
    }
}
