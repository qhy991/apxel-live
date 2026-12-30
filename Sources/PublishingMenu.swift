import AppKit
import UniformTypeIdentifiers

@MainActor
enum PublishingMenu {
    private static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Apxel", isDirectory: true)
    struct Item {
        let title: String
        let icon: String
        let run: @MainActor () -> Void
    }
    static let canPublish = Bundle.main.bundleIdentifier == "com.apxel.Desk.Live"
    static let items = [
        Item(title: "语音发布演练…", icon: "waveform", run: rehearse),
        Item(title: "本机预览 ZIP…", icon: "doc.text.magnifyingglass", run: previewZIP),
        Item(title: "链接生成小红书…", icon: "link", run: generate),
        Item(title: "恢复链接预览…", icon: "arrow.clockwise", run: resumePreview),
        Item(title: "停止链接生成", icon: "stop.circle", run: cancelGeneration)
    ] + (canPublish ? [
        Item(title: "立即发布最新一篇", icon: "bolt.fill", run: publishLatest),
        Item(title: "选择 ZIP 立即发布…", icon: "paperplane", run: { start(.selected) }),
        Item(title: "投递 ZIP 自动排期…", icon: "calendar.badge.plus", run: { start(.schedule) })
    ] : []) + [
        Item(title: "打开待发布文件夹", icon: "folder", run: showInbox),
        Item(title: "查看投递记录", icon: "doc.text", run: showRecords)
    ]
    static weak var statusItem: NSStatusItem?
    private enum Request { case latest, selected, schedule }
    private static var busy = false

    static func publishLatest() { start(.latest) }

    private static func rehearse() {
        guard !busy, let owner = NSApp.delegate as? DeskApp, owner.state.canSelectProfile,
              !owner.state.guideOnly, let archive = chooseZIP("练习语音改标题与确认。只在本机预览，不会发布。",prompt:"开始演练") else { return }
        owner.state.beginPost(archive:archive, spoken:true)
    }

    static func reserveConversation() -> Bool {
        guard !busy else { return false }
        busy = true
        return true
    }

    static func endConversation() { busy = false }

    private static func start(_ request: Request) {
        guard canPublish, !busy else { NSSound.beep(); return }
        busy = true
        Task {
            defer { busy = false }
            guard let archive = await select(request) else { return }
            if request == .schedule, !confirm(archive.lastPathComponent, request) { return }
            await submit(archive, request)
        }
    }

    private static func submit(_ archive: URL, _ request: Request, preview: LinkPreview? = nil) async {
        guard canPublish else { return }
        do {
            try preview?.verify()
            let result: String
            if request == .schedule {
                progress("投递中…")
                result = try await inbox(["--add", archive.path])
            } else {
                (NSApp.delegate as? DeskApp)?.state.releasePublisherModel()
                progress("检查中…")
                let check = try await inbox(["--check-now", archive.path])
                progress("")
                guard let match = check.wholeMatch(of: #/([0-9]{4}-[0-9]{2}-[0-9]{2}) ([0-9a-f]{64}) ([0-9a-f]{64})/#) else {
                    throw DeskError("无法核对发布日期和文件内容，尚未提交。")
                }
                guard confirm(archive.lastPathComponent, request, preview: preview) else { return }
                try preview?.verify()
                let updates = PublishingProgress(source: String(match.3)).track(progress)
                defer { updates.cancel() }
                result = try await inbox(["--publish-now", archive.path, String(match.1), String(match.2)])
            }
            progress("")
            if request == .schedule {
                notify("已加入待发布队列", "「\(archive.lastPathComponent)」已投递。请在「投递记录」中查看小红书是否接受排期。")
            } else {
                notify("小红书发布结果", result.split(whereSeparator: \.isNewline).last.map(String.init) ?? result)
            }
        } catch {
            progress("")
            notify(request == .schedule ? "未能确认投递成功" : "小红书立即发布", "\(archive.lastPathComponent)\n\n\(error.localizedDescription)")
        }
    }

    private enum LinkMode: String, CaseIterable {
        case preview = "仅生成预览"
        case schedule = "生成后自动排期公开发布"
        case immediate = "生成后预览并确认立即发布"
    }

    private static var generation: Task<Void, Never>?

    private static func cancelGeneration() {
        guard let generation else { NSSound.beep(); return }
        generation.cancel()
        progress("正在停止…")
    }

    private final class LinkField: NSTextField {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               let key = event.charactersIgnoringModifiers,
               let action = ["v":"paste:", "a":"selectAll:", "c":"copy:", "x":"cut:"][key],
               let editor = currentEditor() {
                return editor.tryToPerform(NSSelectorFromString(action), with: nil)
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    private static func generate() {
        guard !busy else { NSSound.beep(); return }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "链接生成小红书"
        alert.informativeText = "Apxel 会在 Chrome 中把公开链接和图文要求发送给当前登录的 Gemini。停止生成不会撤回已发送的内容。"
        let source = LinkField()
        source.placeholderString = "https://…"
        source.usesSingleLineMode = true
        source.widthAnchor.constraint(equalToConstant: 328).isActive = true
        let thread = LinkField()
        let threadKey = "GeminiConversation"
        thread.stringValue = UserDefaults.standard.string(forKey: threadKey) ?? ""
        thread.placeholderString = "留空新建对话，或粘贴已有会话地址"
        thread.usesSingleLineMode = true
        thread.widthAnchor.constraint(equalToConstant: 328).isActive = true
        let skill = NSPopUpButton()
        for (title, name) in LinkRequest.skills {
            skill.addItem(withTitle: "\(title) · \(name)")
            skill.lastItem?.representedObject = name
        }
        let mode = NSPopUpButton()
        for choice in canPublish ? LinkMode.allCases : [.preview] {
            mode.addItem(withTitle: choice.rawValue)
            mode.lastItem?.representedObject = choice
        }
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "文章链接"), source],
            [NSTextField(labelWithString: "Gemini 会话"), thread],
            [NSTextField(labelWithString: "图文风格"), skill],
            [NSTextField(labelWithString: "生成后"), mode]
        ])
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        alert.window.initialFirstResponder = source
        alert.addButton(withTitle: "继续")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn,
              let name = skill.selectedItem?.representedObject as? String,
              let choice = mode.selectedItem?.representedObject as? LinkMode else { return }
        let url = source.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let request: LinkRequest
        do {
            let address = thread.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            request = try LinkRequest(url: url, skill: name, conversation: address.isEmpty ? nil : address)
        } catch {
            notify("链接不可用", error.localizedDescription)
            return
        }
        if choice == .schedule, !confirm("将以下链接发送给 Gemini，生成图文后直接投递，无需再次确认。\n\(url)", .schedule) { return }
        UserDefaults.standard.set(request.conversation, forKey: threadKey)
        startLink(.generate(request), choice)
    }

    private final class ResumeAlert: NSAlert {
        @objc func selected(_ picker: NSPopUpButton) {
            buttons.first?.isEnabled = picker.selectedItem?.representedObject is UUID
        }
    }

    private static func resumePreview() {
        guard !busy else { NSSound.beep(); return }
        busy = true
        Task {
            let jobs: [LinkPost.Saved]
            do {
                jobs = try await Task.detached { try LinkPost.savedJobs() }.value
            } catch {
                busy = false
                notify("无法读取预览任务", error.localizedDescription)
                return
            }
            busy = false
            guard !jobs.isEmpty else {
                notify("暂无可恢复的预览", "任务已发送给 Gemini 或已保存图文包后，才会出现在这里。")
                return
            }
            NSApp.activate()
            let alert = ResumeAlert()
            alert.messageText = "恢复链接预览"
            alert.informativeText = "本机已有 ZIP 时直接检查图文。若需继续下载，请先在 Chrome 中选中原 Gemini 对话。恢复时不会重发指令、排期或发布。"
            let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 480, height: 26))
            picker.autoenablesItems = false
            picker.addItem(withTitle: "请选择一条任务")
            picker.lastItem?.isEnabled = false
            for job in jobs {
                let request = job.request
                let date = job.date.formatted(date: .numeric, time: .shortened)
                let action = job.hasArchive ? "本机预览" : "继续下载"
                let skill = LinkRequest.skills.first { $0.name == request.skill }?.label ?? request.skill
                let url = String(request.url.dropFirst("https://".count))
                picker.addItem(withTitle: "\(date) · \(action) · \(skill) · \(request.id.uuidString.prefix(8)) · \(url.prefix(60))")
                picker.lastItem?.representedObject = request.id
                picker.lastItem?.toolTip = request.url
            }
            picker.target = alert
            picker.action = #selector(ResumeAlert.selected(_:))
            alert.accessoryView = picker
            alert.addButton(withTitle: "恢复预览").isEnabled = false
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn,
                  let id = picker.selectedItem?.representedObject as? UUID else { return }
            startLink(.resume(id), .preview)
        }
    }

    private static func startLink(_ source: LinkPost.Source, _ choice: LinkMode) {
        busy = true
        generation = Task {
            defer { busy = false; generation = nil; progress("") }
            do {
                try Task.checkCancellation()
                (NSApp.delegate as? DeskApp)?.state.releasePublisherModel()
                let result = try await LinkPost.preview(source, progress: { progress($0) })
                try Task.checkCancellation()
                generation = nil
                progress("")
                switch (source, choice) {
                case (.resume, _), (_, .preview):
                    try result.verify()
                    showPreview(result)
                case (.generate, .schedule): await submit(result.archive, .schedule, preview: result)
                case (.generate, .immediate): await submit(result.archive, .selected, preview: result)
                }
            } catch {
                progress("")
                if Task.isCancelled {
                    notify("已停止生成，未投递", "停止操作不会撤回已发送给 Gemini 的消息。")
                } else {
                    notify("图文生成未完成，未投递", error.localizedDescription)
                }
            }
        }
    }

    private static func previewZIP() {
        guard !busy else { NSSound.beep(); return }
        busy = true
        Task {
            defer { busy = false }
            guard let archive = chooseZIP("在本机检查图文、拟题和分类，不会投递或发布。", prompt: "预览") else { return }
            (NSApp.delegate as? DeskApp)?.state.releasePublisherModel()
            do {
                let result = try await LinkPost.previewZIP(archive, progress: progress)
                progress("")
                let group = result.infra ? "AI Infra，建议关联 \(Appointment.group) 群聊" : "其他主题，建议不关联群聊"
                NSApp.activate()
                let preview = NSAlert()
                preview.messageText = result.title
                preview.informativeText = "\(result.images) 张图 · 本机预览用时 \(Int(result.elapsedSeconds)) 秒 · 未投递或发布\n\(group)"
                preview.accessoryView = bodyView(result.body)
                preview.addButton(withTitle: "完成")
                preview.runModal()
            } catch {
                progress("")
                notify("本机预览未完成", error.localizedDescription)
            }
        }
    }

    private static func showPreview(_ result: LinkPreview) {
        NSApp.activate()
        let preview = NSAlert()
        preview.messageText = result.draft.title
        preview.informativeText = "共 \(result.draft.images.count) 张图，已保存在本机，本次仅预览。"
        preview.accessoryView = bodyView(result.draft.body)
        preview.addButton(withTitle: "完成")
        preview.addButton(withTitle: "打开图文文件夹")
        if preview.runModal() == .alertSecondButtonReturn { open(result.folder) }
    }

    private static func bodyView(_ body: String) -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 390, height: 230))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        text.isEditable = false
        text.isVerticallyResizable = true
        text.textContainerInset = NSSize(width: 8, height: 8)
        text.textContainer?.widthTracksTextView = true
        text.font = .systemFont(ofSize: 14)
        text.string = body
        scroll.documentView = text
        return scroll
    }

    private static func progress(_ message: String) {
        statusItem?.length = message.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        statusItem?.button?.imagePosition = message.isEmpty ? .imageOnly : .imageLeft
        statusItem?.button?.title = message
    }

    nonisolated static func latestArchive(in folder: URL) throws -> URL? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        var latest: URL?
        var newest = Date.distantPast
        for file in files where file.lastPathComponent.lowercased().hasSuffix("_cards.zip") {
            let info = try file.resourceValues(forKeys: keys)
            guard info.isRegularFile == true, info.isSymbolicLink == false else { continue }
            guard let date = info.contentModificationDate else { return nil }
            if date > newest {
                newest = date
                latest = file
            } else if date == newest {
                latest = nil
            }
        }
        return latest
    }

    private static func select(_ request: Request) async -> URL? {
        var message = request == .schedule ? "选择一篇小红书笔记的 ZIP，下一步确认公开定时发布。" : "选择一篇小红书笔记的 ZIP，下一步确认立即公开发布。"
        if request == .latest {
            progress("查找中…")
            let archive = await Task.detached(priority: .userInitiated) {
                try? latestArchive(in: .downloadsDirectory)
            }.value
            progress("")
            if let archive { return archive }
            message = "无法在「下载」中确定最新的 *_cards.zip，请手动选择要立即发布的 ZIP。"
        }
        return chooseZIP(message, prompt: "下一步")
    }

    private static func chooseZIP(_ message: String, prompt: String) -> URL? {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.message = message
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func confirm(_ description: String, _ request: Request, preview: LinkPreview? = nil) -> Bool {
        NSApp.activate()
        let confirmation = NSAlert()
        let scheduled = request == .schedule
        confirmation.messageText = scheduled ? "授权自动排期并公开发布到小红书？" : "立即公开发布到小红书？"
        let timing = scheduled ? "从明天起自动排期，每个账号每天最多两篇。" : "现在提交，不受自动排期的每日两篇限制。"
        confirmation.informativeText = """
        \(description)

        \(timing)
        Apxel 将使用已配置的账号，AI Infra 相关笔记会关联 Agent4Infra 群聊。
        """
        if !scheduled { confirmation.informativeText += "\n\n提交期间请保持 Chrome 在前台。" }
        if let preview {
            confirmation.informativeText += "\n\n\(preview.draft.title) · \(preview.draft.images.count) 张图"
            confirmation.accessoryView = bodyView(preview.draft.body)
        }
        confirmation.addButton(withTitle: "取消")
        confirmation.addButton(withTitle: scheduled ? "投递并自动排期" : "立即公开发布")
        return confirmation.runModal() == .alertSecondButtonReturn
    }

    nonisolated static func inbox(_ arguments: [String]) async throws -> String {
        guard let script = Bundle.main.url(forResource: "inbox", withExtension: "py") else {
            throw DeskError("未找到小红书发布脚本 inbox.py。")
        }
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        command.arguments = ["-I", script.path] + arguments
        if arguments.first == "--check-now" {
            command.environment = ProcessInfo.processInfo.environment.merging(["APXEL_MENU_PROGRESS": "1"]) { _, value in value }
        }
        let output = Pipe()
        command.standardError = output
        command.standardOutput = output
        try command.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        let message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard command.terminationStatus == 0, !message.isEmpty else {
            throw DeskError(message.split(whereSeparator: \.isNewline).last.map(String.init)
                ?? "无法确认结果，请先核对投递记录和小红书笔记管理。")
        }
        return message
    }

    private static func showInbox() {
        open(root.appendingPathComponent("待发布", isDirectory: true))
    }

    private static func showRecords() {
        let records = root.appendingPathComponent("投递记录.txt")
        open(FileManager.default.fileExists(atPath: records.path) ? records : root)
    }

    private static func open(_ url: URL) {
        do {
            if url.hasDirectoryPath {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            guard NSWorkspace.shared.open(url) else { throw DeskError(url.path) }
        } catch {
            notify("无法打开「\(url.lastPathComponent)」", error.localizedDescription)
        }
    }

    private static func notify(_ title: String, _ detail: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
