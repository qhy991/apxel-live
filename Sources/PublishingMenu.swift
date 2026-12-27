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
    static let items = [
        Item(title: "立即发布最新一篇", icon: "bolt.fill", run: publishLatest),
        Item(title: "选择 ZIP 立即发布…", icon: "paperplane", run: { start(.selected) }),
        Item(title: "投递 ZIP 自动排期…", icon: "calendar.badge.plus", run: { start(.schedule) }),
        Item(title: "打开待发布文件夹", icon: "folder", run: showInbox),
        Item(title: "查看投递记录", icon: "doc.text", run: showRecords)
    ]
    static weak var statusItem: NSStatusItem?
    private enum Request { case latest, selected, schedule }
    private static var busy = false

    static func publishLatest() { start(.latest) }

    private static func start(_ request: Request) {
        guard !busy else { NSSound.beep(); return }
        busy = true
        Task {
            defer { busy = false }
            guard let archive = await select(request) else { return }
            do {
                let arguments: [String]
                if request != .schedule {
                    (NSApp.delegate as? DeskApp)?.state.releasePublisherModel()
                    progress("检查中…")
                    let result = try await inbox(["--check-now", archive.path])
                    progress("")
                    guard let match = result.wholeMatch(of: #/([0-9]{4}-[0-9]{2}-[0-9]{2}) ([0-9a-f]{64})/#) else {
                        throw DeskError("无法核对发布日期和文件内容，尚未提交。")
                    }
                    arguments = ["--publish-now", archive.path, String(match.1), String(match.2)]
                } else {
                    arguments = ["--add", archive.path]
                }
                guard confirm(archive, request) else { return }
                progress(request == .schedule ? "投递中…" : "发布中…")
                let result = try await inbox(arguments)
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
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.message = message
        panel.prompt = "下一步"
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func confirm(_ archive: URL, _ request: Request) -> Bool {
        NSApp.activate()
        let confirmation = NSAlert()
        let scheduled = request == .schedule
        confirmation.messageText = scheduled ? "授权自动排期并公开发布到小红书？" : "立即公开发布到小红书？"
        let timing = scheduled ? "从明天起自动排期，每个账号每天最多两篇。" : "现在提交，不受自动排期的每日两篇限制。"
        confirmation.informativeText = """
        \(archive.lastPathComponent)

        \(timing)
        Apxel 将使用已配置的账号，AI Infra 相关笔记会关联 Agent4Infra 群聊。
        """
        if !scheduled { confirmation.informativeText += "\n\n提交期间请保持 Chrome 在前台。" }
        confirmation.addButton(withTitle: "取消")
        confirmation.addButton(withTitle: scheduled ? "投递并自动排期" : "立即公开发布")
        return confirmation.runModal() == .alertSecondButtonReturn
    }

    private nonisolated static func inbox(_ arguments: [String]) async throws -> String {
        guard let script = Bundle.main.url(forResource: "inbox", withExtension: "py") else {
            throw DeskError("未找到小红书发布脚本 inbox.py。")
        }
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        command.arguments = ["-I", script.path] + arguments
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
