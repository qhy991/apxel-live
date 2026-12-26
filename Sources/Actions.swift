import AppKit

enum Intent {
    case open(String, String, String?)
    case draft(String, generate: Bool)
    case point(String), press(String), type(String), explain, chat

    private static let apps = [
        ("计算器","com.apple.calculator",["计算器","calculator"]),
        ("文本编辑","com.apple.TextEdit",["文本编辑","文本编辑器","textedit"]),
        ("访达","com.apple.finder",["访达","finder"]),
        ("备忘录","com.apple.Notes",["备忘录","notes"]),
        ("日历","com.apple.iCal",["日历","calendar"]),
        ("Safari","com.apple.Safari",["safari","浏览器","safari浏览器"]),
        ("预览","com.apple.Preview",["预览","preview"]),
        ("提醒事项","com.apple.reminders",["提醒事项"]),
        ("地图","com.apple.Maps",["地图"]),
        ("音乐","com.apple.Music",["音乐"]),
        ("照片","com.apple.Photos",["照片"]),
        ("Pages","com.apple.iWork.Pages",["pages"]),
        ("Keynote","com.apple.iWork.Keynote",["keynote","讲演"])
    ]

    static func parse(_ original: String) -> Intent {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,：:"))
        var s = original.trimmingCharacters(in: .whitespacesAndNewlines)
        for filler in ["请","麻烦","帮我","给我","替我"] where s.hasPrefix(filler) {
            s = String(s.dropFirst(filler.count)).trimmingCharacters(in: separators)
        }
        func suffix(_ prefixes: [String]) -> String? {
            guard let p = prefixes.first(where: s.hasPrefix) else { return nil }
            return String(s.dropFirst(p.count)).trimmingCharacters(in: separators)
        }
        if let text = suffix(["打开文本编辑，输入","打开文本编辑，写入","打开文本编辑写入","新建文稿","新建草稿","写入文本编辑","在文本编辑中输入"]), !text.isEmpty {
            return .draft(text, generate: false)
        }
        if let query = suffix(["起草文稿","起草草稿","帮我起草","起草","在文本编辑里写","在文本编辑中写"]), !query.isEmpty {
            return .draft(query, generate: true)
        }
        if let name = suffix(["打开一下","打开","启动","切换到","切到","前往"]) {
            let exact = name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn:"。.!！ "))
            if let item = apps.first(where: { $0.2.contains(exact) }) { return .open(item.0, item.1, nil) }
            for item in apps {
                guard let alias = item.2.sorted(by: { $0.count > $1.count }).first(where: { name.lowercased().hasPrefix($0) }) else { continue }
                var next = String(name.dropFirst(alias.count)).trimmingCharacters(in:separators)
                for prefix in ["然后","再"] where next.hasPrefix(prefix) {
                    next = String(next.dropFirst(prefix.count)).trimmingCharacters(in:separators)
                }
                if ["点击","按下","标出","高亮","解释这个窗口","输入"].contains(where:next.hasPrefix) {
                    return .open(item.0, item.1, next)
                }
            }
        }
        if let x = suffix(["点击一下","点击","按一下","按下","点一下","点开","点"]) { return .press(x) }
        if let x = suffix(["标出来","标出","标亮","高亮","指出","定位","找到","找一下"]) { return .point(x) }
        if let x = suffix(["在当前输入框输入","输入文字","键入","输入","写入"]), !x.isEmpty { return .type(x) }
        if ["解释这个窗口","总结当前窗口","当前窗口有什么","这个窗口","这个页面","这个界面","当前界面","现在的窗口"].contains(where:s.contains) { return .explain }
        return .chat
    }
}

@MainActor
enum MacAction {
    static func open(id: String, document: URL? = nil) async throws -> NSRunningApplication {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            throw DeskError("未安装目标应用。")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        try Task.checkCancellation()
        let app: NSRunningApplication
        if let document {
            app = try await NSWorkspace.shared.open([document], withApplicationAt: appURL, configuration: config)
        } else {
            app = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        }
        for _ in 0..<30 where !app.isActive { try await Task.sleep(for: .milliseconds(50)) }
        guard !app.isTerminated, app.bundleIdentifier == id else { throw DeskError("无法核实启动的应用。") }
        return app
    }

    static func draft(_ text: String) async throws -> (NSRunningApplication, URL) {
        let directory = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true).appendingPathComponent("Apxel Desk", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("草稿-" + UUID().uuidString.prefix(8) + ".txt")
        try Task.checkCancellation()
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        guard try String(contentsOf: url, encoding: .utf8) == text else { throw DeskError("文稿回读失败。") }
        do {
            let app = try await open(id:"com.apple.TextEdit", document: url)
            return (app, url)
        } catch {
            throw DeskError("已写入 \(url.path)，未确认文本编辑已打开。")
        }
    }
}
