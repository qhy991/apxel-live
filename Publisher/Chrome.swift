import AppKit
import ApplicationServices

func logStep(_ message: String) {
    print(message)
    fflush(stdout)
}
func pause(_ seconds: Double) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}
func waitUntil<T>(_ timeout: Double, _ problem: String, _ read: () throws -> T?) throws -> T {
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    repeat {
        if let value = try read() { return value }
        pause(0.24)
    } while ProcessInfo.processInfo.systemUptime < deadline
    throw DeskError(problem)
}

extension AXUIElement {
    func attr(_ key: String) -> AnyObject? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, key as CFString, &v) == .success else { return nil }
        return v
    }
    func element(_ key: String) -> AXUIElement? {
        guard let v = attr(key), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    func string(_ key: String) -> String { attr(key) as? String ?? "" }
    var url: URL? {
        if let u = attr("AXURL") as? URL { return u }
        return URL(string:string("AXURL"))
    }
    func put(_ key: String, _ value: CFTypeRef) throws {
        let status = AXUIElementSetAttributeValue(self, key as CFString, value)
        if status != .success { throw DeskError("Cannot set \(key) (\(status.rawValue)).") }
    }
    var kids: [AXUIElement] { attr("AXChildren") as? [AXUIElement] ?? [] }
    var role: String { string("AXRole") }
    func find(_ predicate: (AXUIElement) -> Bool) -> AXUIElement? {
        var q = [self], index = 0
        while index < q.count && index < 800 {
            let item = q[index]
            if predicate(item) { return item }
            index += 1
            if q.count < 800 { q.append(contentsOf:item.kids.prefix(800 - q.count)) }
        }
        return nil
    }
    func press() throws {
        AXUIElementSetMessagingTimeout(self, 1.2)
        let code = AXUIElementPerformAction(self, kAXPressAction as CFString)
        if code != .success && code != .cannotComplete {
            throw DeskError("AXPress failed \(code.rawValue)")
        }
    }
}

struct Field {
    let el: AXUIElement
    let role, label, value, placeholder, id: String
    let selected: Bool
    let enabled: Bool
    var name: String { label.isEmpty ? value : label }
    init(_ el: AXUIElement) {
        self.el = el
        let keys = ["AXRole","AXTitle","AXDescription","AXValue","AXPlaceholderValue","AXIdentifier","AXSelected","AXEnabled"]
        var values: CFArray?
        AXUIElementCopyMultipleAttributeValues(el, keys as CFArray, [], &values)
        let d = Dictionary(uniqueKeysWithValues:zip(keys, (values as? [AnyObject]) ?? []))
        func text(_ k: String) -> String { d[k] as? String ?? "" }
        role = text("AXRole")
        label = text("AXTitle").isEmpty ? text("AXDescription") : text("AXTitle")
        value = (d["AXValue"] as? NSNumber)?.stringValue ?? text("AXValue")
        placeholder = text("AXPlaceholderValue")
        id = text("AXIdentifier")
        selected = d["AXSelected"] as? Bool == true
        enabled = (d["AXEnabled"] as? Bool) != false
    }
    var caption: String { [label, value, placeholder].joined(separator:" ") }
    static func tree(_ root: AXUIElement, newestFirst: Bool = false) -> [Field] {
        var out = [Field]()
        var remaining = 1500
        func visit(_ el: AXUIElement, depth: Int) {
            guard remaining > 0, depth < 42 else { return }
            remaining -= 1
            let f = Field(el)
            if !newestFirst { out.append(f) }
            defer { if newestFirst { out.append(f) } }
            if depth > 0 && ["AXWebArea","AXImage","AXStaticText","AXLink","AXTextArea","AXTextField","AXSecureTextField"].contains(f.role) { return }
            let children = el.kids
            for i in children.indices {
                guard remaining > 0 else { break }
                visit(children[newestFirst ? children.count - 1 - i : i], depth: depth + 1)
            }
        }
        visit(root, depth:0)
        if newestFirst { out.reverse() }
        return out
    }
}

struct CreatorPage {
    let location: URL
    let root: AXUIElement
    let items: [Field]
    var labels: [String] { items.filter { ["AXStaticText","AXButton","AXHeading","AXLink"].contains($0.role) }.map(\.name) }
    func button(_ title: String) -> Field? {
        let matches = items.filter { $0.role == "AXButton" && $0.name == title && $0.enabled }
        return matches.count == 1 ? matches.first : nil
    }
    func contains(_ s: String) -> Bool { items.contains { $0.caption.contains(s) } }
    var heading: Field? { items.first { $0.role == "AXTextField" && $0.caption.contains("填写标题") } }
    var editor: Field? {
        let a = items.filter { $0.role == "AXTextArea" }
        return a.count == 1 ? a[0] : a.first(where: { $0.placeholder.contains("正文") })
    }
    func signedIn(_ expected: String) -> Bool {
        labels.contains { $0.trimmingCharacters(in:.whitespacesAndNewlines) == expected }
    }
    static let manager = "/new/note-manager", composer = "/publish/publish", success = "/publish/success"
}

@MainActor final class CreatorChrome {
    let app: NSRunningApplication
    let ax: AXUIElement
    private var own: AXUIElement?
    var front: AXUIElement? { ax.element("AXFocusedWindow") ?? ax.element("AXMainWindow") }
    var focused: AXUIElement? { ax.element("AXFocusedUIElement") }
    var panel: AXUIElement? {
        guard let own, let front else { return nil }
        let sheet = own.kids.first { $0.role == "AXSheet" || $0.string("AXIdentifier") == "open-panel" }
        if CFEqual(front,own) { return sheet }
        if let sheet, CFEqual(sheet,front) || sheet.kids.contains(where:{ CFEqual($0,front) }) { return sheet }
        if front.string("AXIdentifier") == "open-panel", let parent = front.element("AXParent"), CFEqual(parent,own) { return front }
        return nil
    }

    init(currentWindow: Bool = false) throws {
        guard AXIsProcessTrusted() else { throw DeskError("Accessibility permission is missing") }
        let bundle = "com.google.Chrome"
        guard let path = NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) else { throw DeskError("Chrome missing") }
        var target: NSRunningApplication?
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at:path,configuration:config) { a,_ in target = a }
        app = try waitUntil(12,"Chrome did not activate") { target?.isActive == true && target?.bundleIdentifier == bundle ? target : nil }
        ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax,1)
        _ = AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        if currentWindow {
            guard let window = front else { throw DeskError("请打开原 Gemini 对话后恢复预览。") }
            own = window
            return
        }
        let before = front
        try key(45,.maskCommand)
        let window: AXUIElement = try waitUntil(10,"Chrome did not open a dedicated window") {
            guard let w = front, w.role == "AXWindow", before.map({!CFEqual(w,$0)}) ?? true else { return nil }
            return w
        }
        own = window
        pause(0.35)
    }
    func guardFocus(allowSheet:Bool = false) throws {
        guard app.isActive && !app.isTerminated && AXIsProcessTrusted() else { throw DeskError("Chrome lost focus or permission") }
        if let w = own {
            if allowSheet {
                guard panel != nil else { throw DeskError("文件面板已关闭或不属于当前发布窗口。") }
                return
            }
            guard let f = front, CFEqual(f,w), panel == nil else { throw DeskError("Chrome active window changed") }
        }
    }
    func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], sheet: Bool = false) throws {
        try guardFocus(allowSheet:sheet)
        for down in [true,false] {
            guard let event = CGEvent(keyboardEventSource:nil, virtualKey:code, keyDown:down) else { throw DeskError("Key dispatch unavailable") }
            event.flags = flags
            // Open panels may be hosted by an AppKit service outside Chrome's process.
            if sheet { event.post(tap: .cghidEventTap) }
            else { event.postToPid(app.processIdentifier) }
        }
        pause(0.115)
    }
    func paste(_ text:String, sheet:Bool = false) throws {
        try guardFocus(allowSheet:sheet)
        let pb = NSPasteboard.general
        pb.clearContents()
        guard pb.setString(text,forType:.string) else { throw DeskError("Pasteboard unavailable") }
        let version = pb.changeCount
        defer { if pb.changeCount == version { pb.clearContents() } }
        try key(9,[.maskCommand],sheet:sheet)
        pause(0.3)
    }
    func route(_ path:String) throws {
        guard [CreatorPage.manager, CreatorPage.composer].contains(path) else { throw DeskError("Unapproved page") }
        try navigate("https://creator.xiaohongshu.com" + path)
    }
    func openGemini(_ request: LinkRequest) throws {
        try navigate(request.conversation ?? "https://gemini.google.com/app")
    }
    private func navigate(_ dest: String) throws {
        try key(37,.maskCommand)
        let bar:AXUIElement = try waitUntil(3,"Chrome address bar unavailable") {
            guard let e = self.focused, e.role == "AXTextField",
                  (e.string("AXDescription")+e.string("AXTitle")).contains(#/(?i)地址|Address and search/#) else { return nil }
            return e
        }
        try bar.put("AXValue",(dest+" ") as CFString)
        pause(0.18)
        guard let f = focused, CFEqual(bar,f), bar.string("AXValue").trimmingCharacters(in:.whitespacesAndNewlines) == dest else {
            throw DeskError("Address readback mismatch")
        }
        try key(36)
    }
    func geminiPage() -> (URL, [Field])? {
        guard let w = own, let root = w.find({ $0.role == "AXWebArea" }),
              let url = root.url, LinkRequest.isGeminiPage(url) else { return nil }
        let fields = Field.tree(root, newestFirst: true)
        guard root.url == url else { return nil }
        return (url, fields)
    }
    func page(_ paths:[String]) throws -> CreatorPage? {
        try creatorPage(allowing: { paths.contains($0.path) })
    }
    func creatorPage(allowing accepts: (URL) -> Bool) throws -> CreatorPage? {
        try guardFocus()
        guard let w = own, let root = w.find({ $0.role == "AXWebArea" }),
              let u = root.url, u.scheme == "https", u.host == "creator.xiaohongshu.com", u.port == nil,
              accepts(u) else { return nil }
        return CreatorPage(location:u,root:root,items:Field.tree(root))
    }
    func read(_ path:String, account:String, timeout:Double = 22, until test:(CreatorPage)->Bool) throws -> CreatorPage {
        try waitUntil(timeout,"Creator page not ready, account mismatch or missing control: \(path)") {
            guard let p = try page([path]), p.signedIn(account), test(p) else { return nil }
            return p
        }
    }
    func click(_ element: AXUIElement, beforePress: () throws -> Void = {}) throws {
        try guardFocus()
        try beforePress()
        try element.press()
        pause(0.32)
    }
}
