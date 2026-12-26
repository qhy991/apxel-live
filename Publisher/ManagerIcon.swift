import AppKit
import ApplicationServices

private extension Field {
    var iconBounds: CGRect? {
        guard enabled, ["AXGroup","AXImage","AXButton","AXStaticText","AXLink"].contains(role),
              let box = el.groupBounds, (8...68).contains(box.width), (8...56).contains(box.height),
              !caption.contains(#/[\p{Han}0-9]/#) else { return nil }
        return box
    }
}

private extension CreatorPage {
    func editHint(at point: CGPoint) -> Bool {
        items.contains { field in
            guard ["AXStaticText","AXHelpTag","AXTooltip","AXGroup"].contains(field.role),
                  Self.isEditLabel(field.name), let box = field.el.groupBounds else { return false }
            return abs(box.midX - point.x) <= 24 && abs(box.midY - point.y) <= 64
        }
    }
}

extension CreatorChrome {
    func editIcon(in row: [Field], title: Field, original: String, page: CreatorPage,
                  refresh: () throws -> CreatorPage) throws -> Field {
        guard let owner = row.first, let frame = owner.el.groupBounds, frame.height <= 400,
              let heading = title.el.groupBounds, frame.intersects(heading)
        else { throw DeskError("无法核对目标笔记的图标范围。") }
        let icons = row.dropFirst().reversed().compactMap { item -> (Field,CGRect)? in
            guard let box = item.iconBounds, frame.insetBy(dx:-2,dy:-2).contains(box),
                  !heading.intersects(box) else { return nil }
            return (item,box)
        }.sorted { $0.1.midX > $1.1.midX }
        logStep("MANAGER icons=\(icons.count) row=\(Int(frame.width))x\(Int(frame.height))")
        var visited = [CGPoint]()
        for (icon,box) in icons {
            guard icon.iconBounds == box, icon.el.isInside(owner.el,depth:24) else { continue }
            let center = CGPoint(x:box.midX,y:box.midY)
            guard !visited.contains(center), !page.editHint(at:center) else { continue }
            try guardFocus()
            guard let point = try? hoverVerifiedControl(icon), point == center else { continue }
            visited.append(point)
            pause(0.65)
            let live = try refresh()
            guard let current = live.items.first(where:{ CFEqual($0.el,icon.el) }),
                  current.enabled, current.el.groupBounds == box,
                  current.el.isInside(owner.el,depth:24), title.el.isInside(owner.el,depth:24)
            else { throw DeskError("悬停后图标或笔记行已变化。") }
            let help = current.el.string("AXHelp")
            let hint = live.editHint(at:point) || CreatorPage.isEditLabel(help) || CreatorPage.isEditLabel(current.name)
            logStep("MANAGER icon=\(visited.count) role=\(current.role) size=\(Int(box.width))x\(Int(box.height)) editHint=\(hint)")
            guard hint else { continue }
            try hoverVerifiedControl(title)
            pause(0.4)
            let reset = try refresh()
            guard !reset.editHint(at:point), case .unrevealed(let anchor,let fields) =
                    try reset.titleEditControl(title:original,diagnose:false),
                  CFEqual(anchor.el,title.el), fields.contains(where:{ CFEqual($0.el,icon.el) }),
                  try hoverVerifiedControl(icon) == point
            else { throw DeskError("无法确认编辑提示与图标的对应关系。") }
            pause(0.65)
            let check = try refresh()
            guard let target = check.items.first(where:{ CFEqual($0.el,icon.el) }),
                  target.enabled, target.el.groupBounds == box, target.el.isInside(owner.el,depth:24),
                  check.editHint(at:point) || CreatorPage.isEditLabel(target.el.string("AXHelp")) ||
                    CreatorPage.isEditLabel(target.name)
            else { throw DeskError("编辑提示未能复现。") }
            logStep("MANAGER edit hint verified twice")
            return target
        }
        throw DeskError("未能在原笔记的图标上核实编辑提示。")
    }
}
