import AppKit

extension DeskApp {
    private func save(_ name: String) async throws {
        try await Task.sleep(for:.milliseconds(180))
        size(center:false)
        host.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw DeskError("无法导出面板。") }
        host.cacheDisplay(in:host.bounds,to:bitmap)
        guard let data = bitmap.representation(using:.png,properties:[:]) else { throw DeskError("面板导出失败。") }
        try data.write(to:URL(fileURLWithPath:name+".png"),options:.atomic)
        print(name,host.bounds.size)
    }
    private func waitForResult() async throws {
        for _ in 0..<800 {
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
        guard state.phase == .review, state.reviewLabel != "确认执行" else { throw DeskError("缺少传输确认") }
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

    private func checkCalculatorControls() async throws {
        guard state.access else { throw DeskError("Apxel Desk MiniCPM 尚无辅助功能授权，未操作窗口。") }
        let calculator = "com.apple.calculator"
        func approve(_ title: String) async throws {
            guard state.phase == .review, state.reviewLabel != "确认执行" else {
                throw DeskError("未准备好推理请求。\(state.message)")
            }
            state.confirm()
            try await waitForResult()
            guard state.phase == .review, state.reviewLabel == "确认执行", state.title == title else {
                throw DeskError("与测试目标不符，已停止。\(state.title)")
            }
            print("proposal", state.title, state.message)
            state.confirm()
            try await waitForResult()
            print("readback", state.message)
        }
        state.example("打开计算器")
        try await approve("打开计算器")
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == calculator else {
            throw DeskError("计算器不在前台。")
        }
        let reader = Desktop()
        func buttons() throws -> [DeskItem] {
            guard app.isActive else { throw DeskError("已切换应用。") }
            return try reader.observe(pid: app.processIdentifier).items.filter(\.canPress)
        }
        try await Task.sleep(for: .milliseconds(400))
        let toggle = ["显示边栏", "隐藏边栏"]
        let initial = try buttons()
        print("buttons", initial.count, "seven", initial.contains { $0.title == "7" })
        guard let first = initial.first(where: { toggle.contains($0.title) })?.title,
              let second = toggle.first(where: { $0 != first }) else { throw DeskError("未发现计算器边栏开关。") }
        for (from, to) in [(first, second), (second, first)] {
            state.inspect()
            guard state.phase == .idle, app.isActive else { throw DeskError("无法读取计算器。") }
            // The diagnostic transmits only these public Calculator button names.
            let allowed = toggle + ["模式", "7", "8", "9", "百分比"]
            let actions = try buttons().filter { allowed.contains($0.title) }.map { MiniTask.Action.press($0) }
            guard actions.count > 1, actions.contains(where: { $0.controlName == from }) else {
                throw DeskError("没有足够的计算器按钮可供比较。")
            }
            print("buttons", actions.map(\.label))
            let goal = "点击" + from
            state.request(try MiniTask(goal:goal, app:"计算器", actions:actions, intent:Intent.parse(goal)))
            try await approve("点击「\(from)」")
            guard try buttons().contains(where: { $0.title == to }) else {
                throw DeskError("未核实边栏变化，请查看计算器。")
            }
            print("verified", from, "->", to)
        }
    }

    func check(studio:Bool) async {
        do {
            print("AX permission",state.access)
            if CommandLine.arguments[1] == "--check-minicpm" {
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
            } else if studio {
                guard CommandLine.arguments.count == 3 else { throw DeskError("缺少测试图片") }
                state.context = try Screen.load(URL(fileURLWithPath:CommandLine.arguments[2]))
                state.example("请看这张截图，紫色卡片上显示有几个文件？总大小是多少？请简短回答。")
                guard state.phase == .review else { throw DeskError("缺少远端确认步骤") }
                print("看图确认",state.title,state.message)
                guard state.message.contains("Tailscale") == (Inference.localVision == nil) else { throw DeskError("传输提示与推理位置不一致") }
                state.confirm()
                try await waitForResult()
                print("Studio", state.message)
                guard state.message.contains("1.41") else { throw DeskError("未读出正确大小") }
                try await save("studio")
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
                guard state.phase == .review && state.message.contains("点击7") && state.reviewLabel != "确认执行" else {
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
