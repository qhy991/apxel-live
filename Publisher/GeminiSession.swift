import AppKit

extension Field: GeminiNode {}

@MainActor final class GeminiSession {
    private let request: LinkRequest
    private let folder: URL
    private let chrome: CreatorChrome
    private var thread: URL?
    private var skillSelected = false

    init(_ request: LinkRequest, folder: URL, resume: Bool) throws {
        self.request = request
        self.folder = folder
        if resume && !FileManager.default.fileExists(atPath: folder.appendingPathComponent("send-started").path) {
            throw DeskError("该任务没有已发送的请求，不能恢复下载。")
        }
        chrome = try CreatorChrome(currentWindow: resume)
    }

    private func wait<T>(_ seconds: Double, every delay: Double = 0.4, _ problem: String,
                         _ check: () throws -> T?) async throws -> T {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            try Task.checkCancellation()
            if let result = try check() { return result }
            try await Task.sleep(for: .seconds(delay))
        } while ProcessInfo.processInfo.systemUptime < end
        throw DeskError(problem)
    }

    private func editorPage() throws -> (Field, [Field])? {
        try chrome.guardFocus()
        guard let (url, fields) = chrome.geminiPage(), request.matchesConversation(url) else { return nil }
        if fields.contains(where: { ["Sign in","登录"].contains($0.name) && ["AXButton","AXLink"].contains($0.role) }) {
            throw DeskError("请先在 Chrome 中登录 Gemini。")
        }
        let editors = fields.filter { $0.role == "AXTextArea" && $0.enabled }
        guard editors.count == 1, let editor = editors.first else { return nil }
        if request.conversation != nil {
            guard GeminiTurn.canContinue(fields) else { return nil }
            try pin(url)
        }
        return (editor, fields)
    }

    private func focusEditor() async throws -> Field {
        try await wait(12, "无法确认 Gemini 输入框焦点，未发送。") {
            guard let (editor, _) = try editorPage() else { return nil }
            if isFocused(editor) { return editor }
            try? editor.el.put("AXFocused", kCFBooleanTrue)
            if editor.el.role == "AXTextArea" && !isFocused(editor) {
                try? editor.el.press()
            }
            return nil
        }
    }

    private func isFocused(_ field: Field) -> Bool {
        chrome.focused.map { CFEqual($0, field.el) } == true || field.el.attr("AXFocused") as? Bool == true
    }

    private func choose() async throws {
        let initial = try await focusEditor()
        guard Draft.normalized(initial.value).isEmpty else {
            throw DeskError("输入框已有内容，未覆盖或发送。")
        }
        let trigger = initial.placeholder.contains("/") && !initial.placeholder.contains("@") ? "/" : "@"
        if trigger == "@" { try chrome.key(19, .maskShift) } else { try chrome.key(44) }
        logStep("GEMINI skill picker trigger=\(trigger)")
        try await Task.sleep(for: .seconds(1))
        guard let (input, fields) = try editorPage() else { throw DeskError("Gemini 输入区已改变。") }
        let options = fields.filter { f in
            f.enabled && (f.name == request.skill || f.name.hasPrefix(request.skill + ",") ||
                          f.name == "@" + request.skill || f.name == "/" + request.skill)
        }
        logStep("GEMINI skill controls=\(options.map(\.role))")
        if let option = options.first(where: { ["AXButton","AXMenuItem","AXRow","AXOption","AXListBoxOption"].contains($0.role) }) ?? options.first(where: { $0.role == "AXStaticText" }) {
            try chrome.guardFocus()
            try? option.el.press()
            try await Task.sleep(for: .seconds(1))
            if let (after, choices) = try editorPage(),
               !["/","@"].contains(Draft.normalized(after.value)),
               choices.contains(where: { $0.caption.contains(request.skill) }) {
                skillSelected = true
                logStep("GEMINI skill selected=\(request.skill)")
                return
            }
        }
        try chrome.guardFocus()
        if !isFocused(input) { _ = try await focusEditor() }
        try chrome.key(53)
        let after = try await focusEditor()
        let token = Draft.normalized(after.value)
        if ["/","@","／","＠"].contains(token) { try chrome.key(51) }
        else if !token.isEmpty { throw DeskError("技能选择结果不明确，未发送。") }
        logStep("GEMINI explicit skill request; require response acknowledgement")
    }

    private func send() async throws {
        try chrome.openGemini(request)
        let editor = try await wait(request.conversation == nil ? 55 : 180, "找不到指定的 Gemini 对话输入框，请检查会话和 Chrome 登录状态。") {
            try editorPage()?.0
        }
        logStep("GEMINI ready editor=\(editor.role) chars=\(editor.value.count)")
        try await Task.sleep(for: .seconds(2))
        if request.conversation == nil { try await choose() }
        let input = try await focusEditor()
        let before = Draft.normalized(input.value)
        guard before.isEmpty || (skillSelected && [request.skill,"/"+request.skill,"@"+request.skill].contains(before)) else {
            throw DeskError("Gemini 输入框已改变，未发送。")
        }
        guard isFocused(input) else { throw DeskError("Gemini 输入框失去焦点，未发送。") }
        let prompt = request.prompt
        try Task.checkCancellation()
        try chrome.paste(prompt)
        let checked = try await wait(8, "无法回读 Gemini 指令，未发送。") { () -> [Field]? in
            guard let (now, fields) = try editorPage(), isFocused(now) else { return nil }
            let content = Draft.normalized(now.value)
            let target = Draft.normalized(prompt)
            return (content == target || content == before + target) ? fields : nil
        }
        try Task.checkCancellation()
        try chrome.guardFocus()
        logStep("GEMINI exact prompt verified")
        let stamp = folder.appendingPathComponent("send-started")
        try Data().write(to: stamp, options: .withoutOverwriting)
        let send = checked.filter { $0.role == "AXButton" && $0.enabled &&
            ["Send message","Send","Send prompt","发送","发送消息","发送提示"].contains($0.name) }
        if send.count == 1 { try chrome.click(send[0].el) }
        else { try chrome.key(36) }
        logStep("GEMINI submitted once; waiting for conversation")
    }

    private struct Attachment {
        let field: Field
        let stem: String
        let source: URL
    }

    private func pin(_ url: URL) throws {
        if let thread {
            guard thread.path == url.path else { throw DeskError("Gemini 会话已切换。") }
            return
        }
        let ref = folder.appendingPathComponent("thread.txt")
        if FileManager.default.fileExists(atPath: ref.path) {
            guard try String(contentsOf: ref, encoding: .utf8) == url.path else { throw DeskError("不是该链接的原会话。") }
        } else {
            try Data(url.path.utf8).write(to: ref, options: .withoutOverwriting)
        }
        thread = url
        logStep("GEMINI thread matched")
    }

    private func attachment() throws -> Attachment? {
        guard let (url, fields) = chrome.geminiPage() else { return nil }
        if request.conversation != nil && !request.matchesConversation(url) {
            throw DeskError("不是指定的 Gemini 会话，停止下载。")
        }
        if thread != nil || request.conversation != nil { try pin(url) }
        guard url.lastPathComponent != "app" else { return nil }
        let turn = try GeminiTurn.match(fields, stem: request.stem, continuing: request.conversation != nil,
                                        requiredSkill: skillSelected ? nil : request.skill)
        guard turn != .awaitingPrompt else { return nil }
        if thread == nil { try pin(url) }
        guard case let .ready(index, stem) = turn else { return nil }
        guard let source = fields[index].el.url, source.host == "contribution.usercontent.google.com" else {
            throw DeskError("Gemini 附件的来源不符合要求，已停止下载。")
        }
        logStep("GEMINI reply finished, attachments=1")
        return Attachment(field: fields[index], stem: stem, source: source)
    }

    func receive(resume: Bool, progress: (String) -> Void) async throws -> URL {
        if !resume {
            progress(request.conversation == nil ? "正在选择 Skill…" : "正在核对指定会话…")
            try await send()
        }
        progress("Gemini 正在制作图文…")
        let result = try await wait(1800, every: 4, "未在 30 分钟内确认图文包，请查看原对话。") {
            try attachment()
        }
        progress("等待下载图文包…")
        let source = result.source
        let match = try GeminiDownload(folder: .downloadsDirectory, stem: result.stem, source: source)
        let item = try await wait(180, every: 1, "请切回本轮 Gemini 窗口，再恢复下载。") { () -> Field? in
            guard (try? chrome.guardFocus()) != nil, let current = try attachment(),
                  current.source == source, current.stem == result.stem else { return nil }
            return current.field
        }
        try chrome.click(item.el)
        logStep("GEMINI download clicked")
        return try await wait(180, every: 1, "无法在下载目录确认本次 ZIP，未使用其他文件。") {
            try match.completed()
        }
    }
}
