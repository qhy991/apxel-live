import AppKit
import ApplicationServices

private let editNames = ["编辑", "编辑笔记"]
private let rowActions = editNames + ["修改", "更多", "删除", "取消定时", "已定时", "定时发布", "立即发布", "数据分析"]

private extension Field {
    var rowLabel: String { name.trimmingCharacters(in:.whitespacesAndNewlines) }

    func showsTitle(_ title: String) -> Bool {
        if rowLabel == title { return true }
        guard role == "AXLink" || role == "AXHeading", let range = rowLabel.range(of:title) else { return false }
        let prefix = rowLabel[..<range.lowerBound].trimmingCharacters(in:.whitespacesAndNewlines)
        let rest = rowLabel[range.upperBound...]
        let suffix = rest.trimmingCharacters(in:.whitespacesAndNewlines)
        let status = ["审核中","已发布","已定时","待发布","定时发布","公开可见","仅自己可见"]
        guard prefix.isEmpty || status.contains(prefix) else { return false }
        return rest.isEmpty || rest.first?.isNewline == true || status.contains(suffix) ||
            ((rest.first?.isWhitespace == true) && suffix.prefixMatch(of:#/^(发表于|发布于|将于|编辑于|定时发布于)?\s*[0-9]{4}-[0-9]{2}-[0-9]{2}/#) != nil)
    }
}

private func titleFields(_ title: String, in fields: [Field]) -> [Field] {
    guard !title.isEmpty else { return [] }
    var matches = [Field]()
    for (index, field) in fields.enumerated() where ["AXStaticText","AXLink","AXHeading","AXButton"].contains(field.role) {
        if field.showsTitle(title) {
            if let last = matches.last, let parent = field.el.element("AXParent"), CFEqual(last.el,parent) { continue }
            matches.append(field)
            continue
        }
        guard field.role == "AXStaticText", !field.rowLabel.isEmpty, title.hasPrefix(field.rowLabel),
              let owner = field.el.element("AXParent") else { continue }
        var joined = field.rowLabel
        for next in fields.dropFirst(index+1) {
            guard next.role == "AXStaticText", let parent = next.el.element("AXParent"), CFEqual(owner,parent) else { break }
            let suffix = title.dropFirst(joined.count)
            if suffix.hasPrefix(" ") { joined += " " }
            joined += next.rowLabel
            guard title.hasPrefix(joined) else { break }
            if joined == title { matches.append(field); break }
        }
    }
    return matches
}

extension CreatorPage {
    func managerTitleCount(_ title: String) -> Int {
        location.path == Self.manager ? titleFields(title,in:items).count : 0
    }

    func titleEditControl(title: String) throws -> Field {
        guard location.path == Self.manager else { throw DeskError("当前页面不是笔记管理。") }
        let targets = titleFields(title,in:items)
        guard targets.count == 1, let anchor = targets.first else {
            logStep("MANAGER title matches=\(targets.count)")
            throw DeskError("笔记管理中未能唯一匹配原题。")
        }
        var node = anchor.el
        var controls = [String]()
        for _ in 0..<42 {
            guard let owner = node.element("AXParent"), !CFEqual(owner,root),
                  !["AXList","AXTable","AXWebArea"].contains(owner.role) else { break }
            let row = Field.tree(owner)
            let dates = row.filter { $0.role == "AXStaticText" && $0.rowLabel.contains(#/[0-9]{4}-[0-9]{2}-[0-9]{2}/#) }
            guard dates.count <= 1, !row.dropFirst().contains(where:{ ["AXRow","AXListItem"].contains($0.role) }),
                  titleFields(title,in:row).count == 1 else { break }
            let actions = row.filter { rowActions.contains($0.rowLabel) }
            controls = actions.map { "\($0.role)/\($0.rowLabel)" }
            let edits = actions.filter { editNames.contains($0.rowLabel) && ["AXButton","AXLink","AXStaticText","AXGroup"].contains($0.role) }
            if !edits.isEmpty {
                let unique = edits.filter { item in
                    guard let parent = item.el.element("AXParent") else { return false }
                    return !edits.contains { CFEqual($0.el,parent) }
                }
                guard unique.count == 1, let edit = unique.first else { break }
                var action = edit
                while !CFEqual(action.el,owner) {
                    guard action.enabled, !["删除","取消定时","立即发布"].contains(where:{ action.caption.contains($0) }),
                          !["AXButton","AXLink"].contains(action.role) || editNames.contains(action.rowLabel),
                          let parent = action.el.element("AXParent"),
                          let container = row.first(where:{ CFEqual($0.el,parent) }) else {
                        throw DeskError("编辑按钮所属控件不明确或不可用。")
                    }
                    action = container
                }
                return edit
            }
            if ["AXListItem","AXRow"].contains(owner.role) || actions.contains(where:{ ["删除","取消定时","立即发布"].contains($0.rowLabel) }) { break }
            node = owner
        }
        logStep("MANAGER titleRole=\(anchor.role) actions=" + controls.prefix(12).joined(separator:" "))
        throw DeskError("无法在目标笔记内唯一识别编辑入口。")
    }
}
