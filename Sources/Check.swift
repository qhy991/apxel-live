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
    func check(studio:Bool) async {
        do {
            print("AX permission",state.access)
            if CommandLine.arguments[1] == "--check-ocr" {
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
                state.studio = true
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
                state.example("二十三加十九等于多少？只写阿拉伯数字。")
                try await waitForResult()
                print("本机",state.message)
                guard state.message.contains("42") else { throw DeskError("本机推理未通过") }
                try await save("answer")
                state.example("起草一条提醒明天下午三点召开性能复盘会的通知")
                try await waitForResult()
                guard state.phase == .review && state.message.contains("复盘") else { throw DeskError("起草验证未通过 " + state.message) }
                print("草稿预览",state.message)
                try await save("draft")
                state.stop()
                state.confirm()
                guard state.phase == .idle else { throw DeskError("取消后仍有待执行操作") }
                state.clear()
                state.watching = true
                state.context = NSImage(size: NSSize(width: 1, height: 1))
                state.example("打开计算器，然后点击7")
                guard state.phase == .review && state.message.contains("点击7") && !state.watching && state.context == nil else {
                    throw DeskError("跟随窗口时未切回操作预览")
                }
                state.stop()
                state.clear()
                state.example("打开计算器")
                guard state.phase == .review else { throw DeskError("启动缺少确认") }
                try await save("preview")
                state.confirm()
                try await waitForResult()
                print("实际启动结果",state.message)
                guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.calculator" else {
                    throw DeskError("计算器未在前台")
                }
                state.clear()
                state.inspect()
                print("操作检查",state.phase, state.message, state.suggestions.count)
                if !state.access && state.phase != .failed { throw DeskError("授权边界错误") }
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
