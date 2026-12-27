import AppKit
import ApplicationServices

enum EditLookup {
    case found(Field)
    case unrevealed(Field, [Field])
}

private let editNames = ["编辑","编辑笔记","修改笔记","编辑内容","修改内容","修改标题","编辑标题"]
private let destructive = ["删除","取消定时","取消发布","立即发布","撤销定时"]
private let scheduled = ["已定时","定时发布","待发布"]
private let rowActions = editNames + destructive + scheduled + [
    "修改","更多","更多操作","设置","权限设置","修改时间","修改定时时间","数据分析","仅支持在App编辑","仅支持在APP编辑"
]

private func actionName(_ value: String) -> String {
    value.replacing(#/[\s\u{200B}-\u{200D}\u{2060}\u{FEFF}\u{FE0F}]+/#, with:"")
        .replacing(#/^\p{Co}+|\p{Co}+$/#, with:"")
}

private extension Field {
    var rowLabel: String { name.trimmingCharacters(in:.whitespacesAndNewlines) }

    var marksNote: Bool {
        role == "AXStaticText" && (scheduled.contains(actionName(rowLabel)) ||
            rowLabel.contains(#/[0-9]{4}-[0-9]{2}-[0-9]{2}/#))
    }

    var actionLabels: [String] {
        guard ["AXButton","AXLink","AXGroup","AXImage"].contains(role) else { return [actionName(rowLabel)] }
        return [rowLabel, value, el.string("AXDescription"), el.string("AXHelp")]
            .map(actionName).filter { !$0.isEmpty }
    }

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
    static func isEditLabel(_ value: String) -> Bool {
        editNames.contains(actionName(value))
    }

    func managerTitleCount(_ title: String) -> Int {
        location.path == Self.manager ? titleFields(title,in:items).count : 0
    }

    private func noteRow(title: String) throws -> (anchor: Field, branch: [Field], row: [Field], boundary: String) {
        guard location.path == Self.manager else { throw DeskError("当前页面不是笔记管理。") }
        let targets = titleFields(title,in:items)
        guard targets.count == 1, let anchor = targets.first else {
            logStep("MANAGER title matches=\(targets.count)")
            throw DeskError("笔记管理中未能唯一匹配原题。")
        }
        var titleBranch = [anchor]
        var row = [Field]()
        var boundary = "root"
        for _ in 0..<42 {
            guard let owner = titleBranch.last?.el.element("AXParent"), !CFEqual(owner,root),
                  !["AXList","AXTable","AXWebArea"].contains(owner.role) else { break }
            let fields = Field.tree(owner)
            let matches = titleFields(title,in:fields)
            guard let parent = fields.first, !fields.dropFirst().contains(where:{ ["AXRow","AXListItem"].contains($0.role) }),
                  matches.count == 1, CFEqual(matches[0].el,anchor.el) else { boundary = "list"; break }
            let markers = fields.filter(\.marksNote)
            let statuses = markers.filter { scheduled.contains(actionName($0.rowLabel)) }.count
            guard statuses <= 1, markers.count - statuses <= 1 else { boundary = "multiple"; break }
            let isRow = ["AXListItem","AXRow"].contains(owner.role)
            if !isRow, let branch = titleBranch.last, !markers.isEmpty, owner.kids.contains(where:{ child in
                guard !CFEqual(child,branch.el), child.role == "AXGroup" else { return false }
                let sibling = Field.tree(child)
                return sibling.contains(where:\.marksNote) && sibling.contains(where:{
                    ["AXHeading","AXStaticText","AXLink"].contains($0.role) && !$0.marksNote &&
                        !$0.rowLabel.isEmpty && !rowActions.contains(actionName($0.rowLabel))
                })
            }) { boundary = "neighbor"; break }
            titleBranch.append(parent)
            if isRow || !markers.isEmpty { row = fields }
            if isRow || fields.contains(where:{ destructive.contains(actionName($0.rowLabel)) }) { boundary = "row"; break }
        }
        return (anchor, titleBranch, row, boundary)
    }

    func verifyImmediateListing(title: String) throws {
        let row = try noteRow(title:title).row
        guard !row.isEmpty, !row.contains(where:{ field in
            let text = actionName(field.rowLabel.replacingOccurrences(of:title,with:""))
            return text.contains("定时") || text.contains("待发布") || text.contains("立即发布")
        }) else {
            throw DeskError("笔记管理未能核实即时发布状态，请核对，禁止重发。")
        }
    }

    func titleEditControl(title: String, diagnose: Bool = true) throws -> EditLookup {
        let (anchor, titleBranch, row, boundary) = try noteRow(title:title)
        var controls = [String]()
        var edits = [Field]()
        for field in row {
            let labels = field.actionLabels
            if let name = labels.first(where:rowActions.contains) {
                controls.append("\(field.role)/\(name)" + (field.enabled ? "" : "/disabled"))
            } else if ["AXButton","AXLink","AXMenuButton","AXPopUpButton","AXImage"].contains(field.role) {
                controls.append("\(field.role)/" + (labels.isEmpty ? "unnamed" : "other"))
            }
            guard ["AXButton","AXLink","AXStaticText","AXGroup","AXImage"].contains(field.role),
                  labels.contains(where:editNames.contains) else { continue }
            guard labels.allSatisfy(editNames.contains), field.enabled,
                  !titleBranch.contains(where:{ CFEqual($0.el,field.el) }) else {
                throw DeskError("编辑入口的名称冲突或不可用。")
            }
            edits.append(field)
        }
        let unique = edits.filter { item in
            guard let parent = item.el.element("AXParent") else { return true }
            return !edits.contains { CFEqual($0.el,parent) }
        }
        guard !unique.isEmpty else {
            if diagnose {
                let roles = Dictionary(grouping:row,by:\.role).map { "\($0.key)=\($0.value.count)" }.sorted()
                logStep("MANAGER titleRole=\(anchor.role) boundary=\(boundary) fields=\(row.count) " +
                    roles.joined(separator:" ") + " actions=" + controls.prefix(18).joined(separator:" "))
            }
            return .unrevealed(anchor,row)
        }
        guard unique.count == 1, let edit = unique.first, let owner = row.first else {
            throw DeskError("目标笔记含有多个编辑入口。")
        }
        guard Field.tree(edit.el).dropFirst().allSatisfy({ child in
            ["AXStaticText","AXGroup","AXImage"].contains(child.role) &&
                child.actionLabels.allSatisfy({ $0.isEmpty || editNames.contains($0) })
        }) else { throw DeskError("编辑入口包含其他操作。") }
        var action = edit
        for _ in 0..<42 {
            let labels = action.actionLabels
            guard action.enabled, !destructive.contains(where:{ action.caption.contains($0) }),
                  !labels.contains(where:{ label in destructive.contains(where:label.contains) }),
                  !["AXButton","AXLink"].contains(action.role) || edits.contains(where:{ CFEqual($0.el,action.el) })
            else { break }
            if CFEqual(action.el,owner.el) { return .found(edit) }
            if !CFEqual(action.el,edit.el), !titleBranch.contains(where:{ CFEqual($0.el,action.el) }),
               Field.tree(action.el).dropFirst().contains(where:{ field in
                   ["AXStaticText","AXHeading"].contains(field.role) && !field.rowLabel.isEmpty &&
                       (scheduled.contains(field.rowLabel) || !rowActions.contains(field.rowLabel))
               }) { break }
            guard let parent = action.el.element("AXParent"),
                  let container = row.first(where:{ CFEqual($0.el,parent) }) else { break }
            action = container
        }
        throw DeskError("编辑按钮所属控件不明确或不可用。")
    }
}
