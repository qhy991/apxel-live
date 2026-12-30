import AppKit

struct LaunchTarget: Equatable {
    let name: String
    let bundleID: String
    let destination: URL?
    let aliases: [String]

    private init(_ name: String, _ bundleID: String, _ aliases: [String], destination: URL? = nil) {
        self.name = name
        self.bundleID = bundleID
        self.aliases = aliases.sorted { $0.count > $1.count }
        self.destination = destination
    }

    static let calculator = LaunchTarget("计算器","com.apple.calculator",["计算器","calculator"])
    static let textEdit = LaunchTarget("文本编辑","com.apple.TextEdit",["文本编辑","文本编辑器","textedit"])
    static let chrome = LaunchTarget("Chrome 谷歌浏览器","com.google.Chrome",
        ["谷歌浏览器","google chrome","google浏览器","google 浏览器","chrome浏览器","chrome 浏览器","chrome","谷歌chrome"])
    static let google = LaunchTarget("Google 谷歌搜索首页",chrome.bundleID,
        ["google","谷歌","谷歌搜索","google搜索","google 搜索","谷歌首页","google首页","google 首页","谷歌搜索首页","google.com","www.google.com"],
        destination: URL(string:"https://www.google.com/")!)
    static let all: [LaunchTarget] = [
        calculator, textEdit,
        .init("访达","com.apple.finder",["访达","finder"]),
        .init("备忘录","com.apple.Notes",["备忘录","notes"]),
        .init("日历","com.apple.iCal",["日历","calendar"]),
        .init("Safari","com.apple.Safari",["safari","浏览器","safari浏览器"]),
        .init("预览","com.apple.Preview",["预览","preview"]),
        .init("提醒事项","com.apple.reminders",["提醒事项"]),
        .init("地图","com.apple.Maps",["地图"]),
        .init("音乐","com.apple.Music",["音乐"]),
        .init("照片","com.apple.Photos",["照片"]),
        chrome, google,
        .init("Pages","com.apple.iWork.Pages",["pages"]),
        .init("Keynote","com.apple.iWork.Keynote",["keynote","讲演"])
    ]
}

enum Intent {
    case open(LaunchTarget, String?)
    case draft(String, generate: Bool)
    case point(String), press(String), type(String), explain, chat

    static func requestsLatestPost(_ text: String) -> Bool {
        let phrase = text.replacing(#/[\s，,。！!]/#, with: "")
        if phrase.wholeMatch(of: #/(?:Apxel|apxel)?(?:请)?(?:帮我|给我)?(?:把|将)最新的?(?:一|1)篇小红书(?:笔记|博文)?(?:立即|现在)?(?:发出去|发了|发布出去)/#) != nil { return true }
        guard let item = phrase.firstMatch(of: #/(?:下载(?:目录|文件夹)(?:下|中|里)?的?)?最新的?(?:一|1)(?:篇|个)(?:博客|博文|笔记|小红书笔记)?/#) else { return false }
        let before = phrase[..<item.range.lowerBound].replacing(#/^请?(?:帮我|给我)?/#, with: "")
        let after = phrase[item.range.upperBound...]
        if before.wholeMatch(of: #/(?:立即|立刻|马上|立马|现在)(?:发布|发送)/#) != nil {
            return after.isEmpty || after == "到小红书"
        }
        if before == "把" || before == "将" {
            return after.wholeMatch(of: #/(?:立即|立刻|马上|立马|现在)(?:发布|发送)到小红书/#) != nil
        }
        return before.wholeMatch(of: #/(?:立即|立刻|马上|立马|现在)(?:把|将)/#) != nil &&
            (after == "发布到小红书" || after == "发送到小红书")
    }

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
        let via = suffix(["用","使用"])
        if let name = via ?? suffix(["打开一下","打开","启动","切换到","切到","前往","进入","访问"]) {
            let end = CharacterSet(charactersIn:"。.!！ ")
            let normalized = name.lowercased()
            let exact = normalized.trimmingCharacters(in:end)
            if via == nil, let item = LaunchTarget.all.first(where: { $0.aliases.contains(exact) }) {
                return .open(item, nil)
            }
            for item in LaunchTarget.all where item.destination == nil && (via == nil || item == .chrome) {
                guard let alias = item.aliases.first(where:normalized.hasPrefix) else { continue }
                var next = String(name.dropFirst(alias.count)).trimmingCharacters(in:separators)
                for prefix in ["然后","再"] where next.hasPrefix(prefix) {
                    next = String(next.dropFirst(prefix.count)).trimmingCharacters(in:separators)
                }
                if item == .chrome, let verb = ["打开","进入","访问","前往"].first(where:next.hasPrefix) {
                    let site = next.dropFirst(verb.count).lowercased().trimmingCharacters(in:end)
                    if LaunchTarget.google.aliases.contains(site) { return .open(.google, nil) }
                }
                if via == nil, ["点击","按下","标出","高亮","解释这个窗口","输入"].contains(where:next.hasPrefix) {
                    return .open(item, next)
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
    static func open(_ target: LaunchTarget) async throws -> NSRunningApplication {
        try await open(id: target.bundleID, document: target.destination)
    }

    private static func open(id: String, document: URL?) async throws -> NSRunningApplication {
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
            let app = try await open(id:LaunchTarget.textEdit.bundleID, document: url)
            return (app, url)
        } catch {
            throw DeskError("已写入 \(url.path)，未确认文本编辑已打开。")
        }
    }
}
