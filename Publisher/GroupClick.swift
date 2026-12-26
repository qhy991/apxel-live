import AppKit
import ApplicationServices

extension AXUIElement {
    var groupBounds: CGRect? {
        var position = CGPoint.zero, size = CGSize.zero
        guard let p = attr("AXPosition"), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attr("AXSize"), CFGetTypeID(s) == AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue, .cgPoint, &position),
              AXValueGetValue(s as! AXValue, .cgSize, &size),
              position.x.isFinite, position.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin:position, size:size)
    }

    func isInside(_ owner: AXUIElement, depth: Int) -> Bool {
        var node: AXUIElement? = self
        for _ in 0...depth {
            guard let item = node else { return false }
            if CFEqual(item,owner) { return true }
            node = item.element("AXParent")
        }
        return false
    }

    fileprivate func hitsGroup(_ target: AXUIElement, at point: CGPoint) -> Bool {
        if isInside(target,depth:4) { return true }
        // A web selector can put its transparent input over the visible label.
        let name = Field(target).name
        var node = target
        for _ in 0..<2 {
            guard let parent = node.element("AXParent"),
                  ["AXGroup","AXButton","AXPopUpButton","AXComboBox"].contains(parent.role)
            else { break }
            node = parent
            guard let box = parent.groupBounds, box.contains(point), box.height <= 80, box.width <= 640
            else { continue }
            if CFEqual(self,parent) { return true }
            guard ["AXGroup","AXTextField"].contains(role), isInside(parent,depth:2),
                  let overlay = groupBounds, overlay.contains(point), box.insetBy(dx:-2,dy:-2).contains(overlay)
            else { continue }
            let covering = Field(self)
            return covering.enabled && covering.value.isEmpty &&
                (covering.label.isEmpty || covering.label == name) &&
                (covering.placeholder.isEmpty || covering.placeholder == name)
        }
        return false
    }
}

extension CreatorChrome {
    @discardableResult func hoverVerifiedControl(_ field: Field) throws -> CGPoint {
        let system = AXUIElementCreateSystemWide()
        func checkedCenter() throws -> CGPoint? {
            try guardFocus()
            let live = Field(field.el)
            guard live.enabled, live.role == field.role, live.caption == field.caption, let window = front,
                  field.el.element("AXWindow").map({ CFEqual($0,window) }) ?? field.el.isInside(window,depth:48)
            else { throw DeskError("控件或所属窗口发生变化。") }
            guard let box = field.el.groupBounds else { return nil }
            let center = CGPoint(x:box.midX,y:box.midY)
            var result: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system,Float(center.x),Float(center.y),&result) == .success,
                  let hit = result, hit.hitsGroup(field.el,at:center) else { return nil }
            return center
        }
        var point = try checkedCenter()
        if point == nil {
            try guardFocus()
            let status = AXUIElementPerformAction(field.el,"AXScrollToVisible" as CFString)
            logStep("CONTROL scroll status=\(status.rawValue)")
            point = try waitUntil(3,"控件不可见或被遮挡，未点击。",checkedCenter)
        }
        guard let point, let move = CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:point,mouseButton:.left)
        else { throw DeskError("无法生成悬停事件。") }
        move.flags = []
        move.post(tap:.cghidEventTap)
        pause(0.15)
        guard try checkedCenter() == point else { throw DeskError("控件位置发生变化，未点击。") }
        return point
    }

    func clickVerifiedControl(_ field: Field) throws {
        let point = try hoverVerifiedControl(field)
        guard let down = CGEvent(mouseEventSource:nil,mouseType:.leftMouseDown,mouseCursorPosition:point,mouseButton:.left),
              let up = CGEvent(mouseEventSource:nil,mouseType:.leftMouseUp,mouseCursorPosition:point,mouseButton:.left)
        else { throw DeskError("无法生成点击事件。") }
        for event in [down,up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState,value:1)
        }
        try guardFocus()
        down.post(tap:.cghidEventTap)
        up.post(tap:.cghidEventTap)
        pause(0.4)
        logStep("CONTROL click hit-tested role=\(field.role)")
    }
}
