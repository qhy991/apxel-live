import AppKit
import Carbon

extension ComputerTarget {
    func location(in bounds: CGRect, controls: [CGRect?]) throws -> CGPoint {
        switch self {
        case .id(let n):
            guard n > 0, n <= controls.count, let rect = controls[n-1], bounds.intersects(rect) else {
                throw DeskError("找不到编号对应的可见控件。")
            }
            return CGPoint(x:rect.midX, y:rect.midY)
        case .point(let x,let y):
            guard (0...1000).contains(x), (0...1000).contains(y), bounds.width > 1, bounds.height > 1 else {
                throw DeskError("位置超出目标窗口。")
            }
            return CGPoint(x:bounds.minX + CGFloat(x) * (bounds.width-1) / 1000,
                           y:bounds.minY + CGFloat(y) * (bounds.height-1) / 1000)
        }
    }
}

enum ComputerInput {
    static let keys: [String:(CGKeyCode,CGEventFlags)] = [
        "cmd+l": (CGKeyCode(kVK_ANSI_L),.maskCommand), "cmd+f": (CGKeyCode(kVK_ANSI_F),.maskCommand),
        "cmd+a": (CGKeyCode(kVK_ANSI_A),.maskCommand), "cmd+c": (CGKeyCode(kVK_ANSI_C),.maskCommand),
        "cmd+t": (CGKeyCode(kVK_ANSI_T),.maskCommand), "cmd+z": (CGKeyCode(kVK_ANSI_Z),.maskCommand),
        "cmd+shift+z": (CGKeyCode(kVK_ANSI_Z),[.maskCommand,.maskShift]),
        "tab": (CGKeyCode(kVK_Tab),[]), "shift+tab": (CGKeyCode(kVK_Tab),.maskShift),
        "space": (CGKeyCode(kVK_Space),[]), "return": (CGKeyCode(kVK_Return),[]),
        "escape": (CGKeyCode(kVK_Escape),[]), "left": (CGKeyCode(kVK_LeftArrow),[]),
        "right": (CGKeyCode(kVK_RightArrow),[]), "up": (CGKeyCode(kVK_UpArrow),[]),
        "down": (CGKeyCode(kVK_DownArrow),[]), "pageup": (CGKeyCode(kVK_PageUp),[]),
        "pagedown": (CGKeyCode(kVK_PageDown),[])
    ]

    private static func tagged(_ event: CGEvent?) throws -> CGEvent {
        guard let event else { throw DeskError("无法创建原生输入事件。") }
        event.setIntegerValueField(.eventSourceUserData, value:0x4150584C)
        event.flags = []
        return event
    }

    static func key(_ key: String, pid: pid_t) throws {
        guard let (code,flags) = keys[key] else { throw DeskError("不支持这个快捷键。") }
        let events = try [true,false].map { try tagged(CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:$0)) }
        for event in events {
            event.flags = flags
            event.postToPid(pid)
        }
    }

    @MainActor static func pointer(_ action: ComputerAction, from start: CGPoint, to end: CGPoint?,
                                   check: () throws -> Void) async throws {
        func mouse(_ kind: CGEventType, at point: CGPoint, count: Int64 = 0) throws -> CGEvent {
            let event = try tagged(CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:point,mouseButton:.left))
            event.setIntegerValueField(.mouseEventClickState,value:count)
            return event
        }
        switch action {
        case .hover:
            try mouse(.mouseMoved,at:start).post(tap:.cghidEventTap)
        case .scroll(_,let delta):
            guard (-1000...1000).contains(delta), delta != 0 else { throw DeskError("滚动距离无效。") }
            let event = try tagged(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:1,
                                           wheel1:Int32(-delta),wheel2:0,wheel3:0))
            event.location = start
            event.post(tap:.cghidEventTap)
        case .click, .doubleClick:
            let count: Int64
            if case .doubleClick = action { count = 2 } else { count = 1 }
            for n in 1...count {
                let down = try mouse(.leftMouseDown,at:start,count:n)
                let up = try mouse(.leftMouseUp,at:start,count:n)
                down.post(tap:.cghidEventTap)
                up.post(tap:.cghidEventTap)
            }
        case .drag:
            guard let end else { throw DeskError("缺少拖动终点。") }
            let up = try mouse(.leftMouseUp,at:start,count:1)
            try mouse(.leftMouseDown,at:start,count:1).post(tap:.cghidEventTap)
            defer { up.post(tap:.cghidEventTap) }
            for i in 1...14 {
                try await Task.sleep(for:.milliseconds(16))
                try check()
                let t = CGFloat(i)/14
                let point = CGPoint(x:start.x + (end.x-start.x)*t,y:start.y + (end.y-start.y)*t)
                try mouse(.leftMouseDragged,at:point,count:1).post(tap:.cghidEventTap)
                up.location = point
            }
        default: throw DeskError("不是指针操作。")
        }
    }
}
