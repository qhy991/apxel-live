import AppKit
import UniformTypeIdentifiers

@MainActor
enum PublishingMenu {
    private static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Apxel", isDirectory: true)
    private static var adding = false

    static func addArchive() {
        guard !adding else { NSSound.beep(); return }
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.message = "选择一篇小红书笔记的 ZIP，下一步确认公开定时发布。"
        panel.prompt = "下一步"
        guard panel.runModal() == .OK, let archive = panel.url else { return }

        let confirmation = NSAlert()
        confirmation.messageText = "授权自动排期并公开发布到小红书？"
        confirmation.informativeText = """
        \(archive.lastPathComponent)

        Apxel 将使用已配置的账号自动提交，每个账号每天最多两篇。AI Infra 相关笔记会关联 Agent4Infra 群聊。
        """
        confirmation.addButton(withTitle: "取消")
        confirmation.addButton(withTitle: "投递并自动排期")
        guard confirmation.runModal() == .alertSecondButtonReturn else { return }

        adding = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try enqueue(archive) }
            DispatchQueue.main.async {
                adding = false
                switch result {
                case .success:
                    notify("已加入待发布队列", "「\(archive.lastPathComponent)」已投递。请在「投递记录」中查看小红书是否接受排期。")
                case .failure(let error):
                    notify("未能确认投递成功", error.localizedDescription)
                }
            }
        }
    }

    private nonisolated static func enqueue(_ archive: URL) throws {
        guard let script = Bundle.main.url(forResource: "inbox", withExtension: "py") else {
            throw DeskError("未找到小红书发布脚本 inbox.py。")
        }
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        command.arguments = ["-I", script.path, "--add", archive.path]
        let errors = Pipe()
        command.standardError = errors
        command.standardOutput = FileHandle.nullDevice
        try command.run()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        command.waitUntilExit()
        guard command.terminationStatus == 0 else {
            throw DeskError(message.split(whereSeparator: \.isNewline).last.map(String.init) ?? "请先检查待发布文件夹和投递记录。")
        }
    }

    static func showInbox() {
        open(root.appendingPathComponent("待发布", isDirectory: true))
    }

    static func showRecords() {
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
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
