import Foundation

enum PostCommand: Equatable {
    case pause, resume, cancel, status, replace(String), include(String), approve(String), unknown

    static func parse(_ text: String) -> Self {
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,。.!！：:"))
        var line = text.trimmingCharacters(in:trim)
        line = line.replacing(#/^(?:[Aa]pxel|阿普|请你|请|帮我)[\s，,]*/#, with:"")
        let compact = line.replacing(#/[\s，,。！!]/#, with:"")
        switch compact {
        case "取消","取消发布","停止","停止发布","不要发了","别发了","不发了","取消任务": return .cancel
        case "等一下","等一等","等等","暂停","暂停一下","先别发","停一下","等下","先暂停": return .pause
        case "继续","恢复","继续准备","继续发布","恢复任务": return .resume
        case "进度","怎么样了","现在怎么样了","准备好了吗","到哪了","读一下标题","再说一遍": return .status
        default: break
        }
        if let m = line.wholeMatch(of: #/确认(?:公开)?发布[\s，,]*([1-9一二三四五六七八九]{1})\s*([1-9一二三四五六七八九]{1})/#) {
            let words = Array("一二三四五六七八九")
            return .approve([m.1,m.2].map { s in words.firstIndex(of:s.first!).map { String($0 + 1) } ?? String(s) }.joined())
        }
        let stripped = line.replacing(#/^(?:等一下|等一等|等下|等等|停一下|暂停一下|先别发)[\s，,。]*/#, with:"")
        if let m = stripped.wholeMatch(of: #/(?:请|帮我)?(?:把|在)?标题(?:里|中|上)?(?:面)?(?:给我)?(改成|换成|改为|加上|加个|加入|加)(.*)/#) {
            let value = String(m.2).trimmingCharacters(in:trim.union(CharacterSet(charactersIn:"「」“”\"")))
                .replacing(#/(?i)(?:mini|迷你)\s*c\s*p\s*m/#, with:"MiniCPM")
            return m.1.hasPrefix("加") ? .include(value) : .replace(value)
        }
        return stripped != line ? .pause : .unknown
    }

    var interrupts: Bool {
        switch self {
        case .pause, .cancel, .replace, .include: return true
        default: return false
        }
    }

    func title(from current: String) throws -> String {
        let title: String
        switch self {
        case .replace(let value): title = value
        case .include(let word):
            guard !word.isEmpty else { throw DeskError("没听清要加的词，请再说一次。") }
            if current.localizedCaseInsensitiveContains(word) { return current }
            let extended = word + " " + current
            if extended.utf16.count > 20, let question = current.firstMatch(of: #/如何|为什么|怎么|为何|能否/#) {
                title = word + " " + current[question.range.lowerBound...]
            } else { title = extended }
        default: throw DeskError("请说出要改的标题。")
        }
        guard TitleSource.wellFormed(title) else {
            throw DeskError("标题需要在 20 字以内。请说「标题改成」加完整新标题，或在下方输入。")
        }
        return title
    }
}
