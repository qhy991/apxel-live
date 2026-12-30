import AppKit
import ApplicationServices
import ScreenCaptureKit

struct DeskSnapshot {
    let title: String
    let items: [DeskItem]
    let complete: Bool

    func sameWindow(as previous: DeskSnapshot) -> Bool {
        guard let a = items.first?.window, let b = previous.items.first?.window else { return false }
        return a.app == b.app && CFEqual(a.node, b.node)
    }

    @MainActor func changedCalculatorValues(from before: DeskSnapshot) -> [(String, String)] {
        items.compactMap { current in
            guard current.window.app.bundleIdentifier == "com.apple.calculator", current.window.app.isActive,
                  ["AXStaticText", "AXTextField", "AXTextArea"].contains(current.role),
                  let old = before.items.first(where: {
                      $0.role == current.role && $0.identifier == current.identifier && $0.window.app == current.window.app &&
                      CFEqual($0.window.node, current.window.node) && CFEqual($0.node, current.node)
                  }) else { return nil }
            let previous = old.value ?? old.title
            let shown = current.value ?? current.title
            return shown != previous ? (previous, shown) : nil
        }
    }
}

struct DeskItem {
    let title: String
    let role: String
    let canPress: Bool
    var application: NSRunningApplication { window.app }
    var calculatorButtonIdentifier: String? {
        guard canPress, role == "AXButton", window.app.bundleIdentifier == "com.apple.calculator" else { return nil }
        return identifier
    }
    fileprivate var isCalculatorSidebar: Bool {
        role == "AXButton" && window.app.bundleIdentifier == "com.apple.calculator" &&
        (title == "显示边栏" || title == "隐藏边栏")
    }
    var canWrite: Bool { writeAttribute != nil }
    let rect: CGRect?
    let restriction: String?
    fileprivate let canPressByName: Bool
    fileprivate let window: DeskWindow
    fileprivate let node: AXUIElement
    fileprivate let identifier: String
    fileprivate let value: String?
    fileprivate let focusedSearch: Bool
    fileprivate let computer: Bool
    fileprivate let selection: NSRange?
    fileprivate let writeAttribute: String?
}

fileprivate struct DeskWindow {
    let app: NSRunningApplication
    let node: AXUIElement
    let title: String
    let bounds: CGRect
}

private struct ControlError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private extension AXUIElement {
    func read(_ keys: [String], timeout: Float = 0.045) -> [String: AnyObject] {
        AXUIElementSetMessagingTimeout(self, timeout)
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(self, keys as CFArray, [], &values) == .success,
              let results = values as? [AnyObject] else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(keys, results))
    }

    func children(role: String, limit: Int) -> [AXUIElement]? {
        // Layout groups can expose an incomplete AXVisibleChildren projection.
        let structural = role == "AXWindow" || role == "AXGroup" || role == "AXSplitGroup"
        let keys = structural ? [kAXChildrenAttribute, kAXVisibleChildrenAttribute]
                              : [kAXVisibleChildrenAttribute, kAXChildrenAttribute]
        for name in keys {
            var result: CFArray?
            let status = AXUIElementCopyAttributeValues(self, name as CFString, 0, limit, &result)
            if status == .success { return result as? [AXUIElement] }
            if status != .attributeUnsupported && status != .noValue && status != .notImplemented { return nil }
        }
        return []
    }

    func settable(_ key: String) -> Bool {
        var allowed: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, key as CFString, &allowed) == .success && allowed.boolValue
    }

    func dispatch(_ action: () -> AXError) -> AXError {
        // An action can synchronously open a view and outlast the short tree-read timeout.
        AXUIElementSetMessagingTimeout(self, 0.4)
        return action()
    }

    var pressable: Bool {
        var names: CFArray?
        return AXUIElementCopyActionNames(self, &names) == .success &&
            (names as? [String])?.contains(kAXPressAction) == true
    }
}

private extension Dictionary where Key == String, Value == AnyObject {
    var applicationWindow: AXUIElement? {
        element("AXFocusedWindow") ?? element("AXMainWindow")
    }

    func element(_ key: String) -> AXUIElement? {
        guard let raw = self[key], CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    func unpack<T>(_ key: String, _ type: AXValueType, _ result: inout T) -> Bool {
        guard let raw = self[key], CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        return withUnsafeMutablePointer(to: &result) { AXValueGetValue(raw as! AXValue, type, $0) }
    }

    var frame: CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        guard unpack("AXPosition", .cgPoint, &point), unpack("AXSize", .cgSize, &size),
              point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }

    func text(_ key: String) -> String { self[key] as? String ?? "" }
}

@MainActor final class Desktop {
    struct WindowNotReady: LocalizedError {
        var errorDescription: String? { "没有可读取的窗口，请切回目标应用后重试。" }
    }

    private var overlay: NSPanel?
    private var dismiss: Task<Void, Never>?
    var trusted: Bool { AXIsProcessTrusted() }
    func askPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    private static let supported: Set<String> = [
        "com.apple.calculator", "com.apple.TextEdit", "com.apple.finder", "com.apple.Notes",
        "com.apple.Preview", "com.apple.iWork.Pages", "com.apple.iWork.Keynote", "com.apple.iWork.Numbers",
        "com.apple.iCal", "com.apple.Safari", "com.apple.mail", "com.apple.Music", "com.apple.Maps",
        "com.apple.Photos", "com.apple.reminders", "com.apxel.Desk"
    ]
    private static let sensitive = ["terminal", "iterm", "alacritty", "ghostty", "warp-terminal", "warp-stable",
        "wezterm", "kitty", "hyperterm", "shell", "vscode", "cursor", "password", "keychain", "securityagent",
        "bitwarden", "keepass", "passkey", "终端", "钥匙串", "密码", "口令", "验证码", "登录", "sign in"]
    private static let unsafeActions = ["send", "submit", "delete", "trash", "erase", "remove", "buy", "purchase",
        "pay", "install", "allow", "confirm", "publish", "post", "share", "transfer", "sign in", "发送", "提交",
        "删除", "废纸篓", "抹掉", "移除", "购买", "支付", "安装", "允许", "确认", "发布", "共享", "转账"]
    private static let pressRoles = ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXDisclosureTriangle"]
    private static let browsers = ["com.google.Chrome", "com.apple.Safari"]
    private static let taskApps = supported.union(browsers).union(["com.apxel.Live.Lab"])

    static func blocked(_ identity: String, subrole: String) -> Bool {
        unsafeActions.contains(where: identity.lowercased().contains) ||
            ["AXCloseButton", "AXDefaultButton"].contains(subrole)
    }

    private func window(for pid: pid_t) throws -> DeskWindow {
        guard trusted else { throw ControlError("请先在系统设置中允许辅助功能。") }
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let id = app.bundleIdentifier else { throw ControlError("无法验证目标应用。") }
        let identity = (id + " " + (app.localizedName ?? "")).lowercased()
        guard !Self.sensitive.contains(where: identity.contains) else { throw ControlError("无法查看终端或敏感应用。") }
        let root = AXUIElementCreateApplication(pid)
        let keys = ["AXFocusedWindow", "AXMainWindow"]
        var selected = root.read(keys).applicationWindow
        if selected == nil, id == "com.apple.calculator", app.isActive, !app.isTerminated, trusted {
            selected = root.read(keys, timeout: 0.18).applicationWindow
            guard app.isActive, !app.isTerminated, trusted else { throw ComputerStale() }
        }
        guard let node = selected else { throw WindowNotReady() }
        let info = node.read(["AXTitle", "AXMinimized", "AXPosition", "AXSize", "AXSubrole"])
        let title = info.text("AXTitle")
        guard !Self.sensitive.contains(where: title.lowercased().contains),
              info.text("AXSubrole") != "AXSystemDialog" else { throw ControlError("无法查看敏感窗口。") }
        guard let bounds = info.frame, info["AXMinimized"] as? Bool != true else {
            throw ControlError("请先展开目标窗口。")
        }
        return DeskWindow(app: app, node: node, title: title.isEmpty ? app.localizedName ?? id : title, bounds: bounds)
    }

    func observe(pid: pid_t) throws -> DeskSnapshot {
        let target = try window(for:pid)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        let first = snapshot(target, computer:false)
        // Calculator can initially expose only its two toolbar controls.
        guard target.app.bundleIdentifier == "com.apple.calculator", target.app.isActive,
              first.items.filter(\.canPress).count <= 2 else { return first }
        try current(target)
        guard ProcessInfo.processInfo.systemUptime < deadline else { return first }
        let second = snapshot(target, computer:false, deadline:deadline)
        try current(target)
        return second
    }

    private func snapshot(_ window: DeskWindow, computer: Bool, toolbarOnly: Bool = false,
                          deadline: TimeInterval = ProcessInfo.processInfo.systemUptime + 0.18) -> DeskSnapshot {
        let pid = window.app.processIdentifier
        let bundle = window.app.bundleIdentifier ?? ""
        let allowed = (computer ? Self.taskApps : Self.supported).contains(bundle)
        var items = [DeskItem]()
        var queue = [(window.node, window.bounds, false)]
        var index = 0
        var complete = true
        while index < queue.count && items.count < 90 && ProcessInfo.processInfo.systemUptime < deadline {
            let (node, bounds, web) = queue[index]
            index += 1
            let data = node.read(["AXRole", "AXSubrole", "AXIdentifier", "AXTitle", "AXDescription", "AXPlaceholderValue",
                                  "AXHidden", "AXProtectedContent", "AXPosition", "AXSize", "AXEnabled", "AXFocused"])
            let role = data.text("AXRole")
            guard !role.isEmpty else { complete = false; continue }
            let label = [data.text("AXTitle"), data.text("AXDescription"), data.text("AXPlaceholderValue")]
            let identity = (label + [data.text("AXIdentifier"), data.text("AXSubrole")]).joined(separator: " ").lowercased()
            guard !role.hasPrefix("AXMenu"), role != "AXSheet",
                  data["AXHidden"] as? Bool != true, data["AXProtectedContent"] as? Bool != true,
                  !identity.contains("secure"), !Self.sensitive.contains(where: identity.contains) else { continue }
            let rect = data.frame?.intersection(bounds)
            if let rect, rect.isNull || rect.isEmpty { continue }
            let inWeb = web || role == "AXWebArea"
            let editable = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role)
            let button = Self.pressRoles.contains(role)
            if let rect, editable || button || role == "AXStaticText" || role == "AXLink" {
                let state = node.read(["AXValue", "AXSelectedTextRange"])
                let value = state["AXValue"] as? String ?? (state["AXValue"] as? NSNumber)?.stringValue
                let search = role == "AXSearchField" || data.text("AXSubrole") == "AXSearchField"
                let fallback = search ? "搜索框" : role == "AXTextArea" ? "编辑区" : "输入框"
                let caption = label.first { !$0.isEmpty } ?? (editable ? fallback : value ?? "")
                var restriction: String?
                var owner: pid_t = 0
                if !allowed || (inWeb && !(computer && Self.browsers.contains(bundle))) ||
                    AXUIElementGetPid(node, &owner) != .success || owner != pid {
                    restriction = "当前应用或网页只可查看和标亮。"
                } else if data["AXEnabled"] as? Bool == false {
                    restriction = "控件已停用。"
                } else if (button || (computer && !editable)) && Self.blocked(identity + " " + caption, subrole:data.text("AXSubrole")) {
                    restriction = "不支持发送、删除或确认等操作。"
                }
                var range = CFRange()
                var selection: NSRange?
                var write: String?
                if editable, restriction == nil, let value, value.utf16.count <= 65536 {
                    if state.unpack("AXSelectedTextRange", .cfRange, &range), range.location >= 0, range.length >= 0,
                       range.location <= value.utf16.count, range.length <= value.utf16.count - range.location,
                       node.settable("AXSelectedText") {
                        selection = NSRange(location: range.location, length: range.length)
                        write = "AXSelectedText"
                    } else if value.isEmpty && node.settable("AXValue") {
                        write = "AXValue"
                    }
                }
                if !caption.isEmpty {
                    let title = String(caption.prefix(160))
                    let canPress = button && restriction == nil && node.pressable
                    let item = DeskItem(title: title, role: role,
                        canPress: canPress, rect: rect, restriction: restriction,
                        canPressByName: canPress && title == label[0] && data["AXEnabled"] as? Bool == true,
                        window: window, node: node, identifier: data.text("AXIdentifier"), value: value,
                        focusedSearch: search && data["AXFocused"] as? Bool == true, computer:computer,
                        selection: selection, writeAttribute: write)
                    if editable && data["AXFocused"] as? Bool == true { items.insert(item, at: 0) }
                    else { items.append(item) }
                }
            }
            if !button && !editable && role != "AXStaticText" {
                let limit = min(80, 240 - queue.count)
                guard limit > 0, let children = node.children(role:role,limit:limit + 1) else {
                    complete = false
                    continue
                }
                if children.count > limit { complete = false }
                if toolbarOnly && CFEqual(node, window.node) {
                    // The history table can be incomplete even when the toolbar is fully readable.
                    let bars = children.prefix(limit).filter {
                        let role = $0.read(["AXRole"]).text("AXRole")
                        if role.isEmpty { complete = false }
                        return role == "AXToolbar"
                    }
                    guard bars.count == 1 else { complete = false; break }
                    queue.append((bars[0], rect ?? bounds, inWeb))
                } else {
                    queue += children.prefix(limit).map { ($0, rect ?? bounds, inWeb) }
                }
            }
        }
        return DeskSnapshot(title:window.title,items:items,complete:complete && index == queue.count)
    }

    private func resolve(_ original: DeskItem) throws -> (DeskSnapshot, DeskItem) {
        let app = original.window.app
        guard !app.isTerminated else { throw ControlError("目标应用已退出，请重新查看。") }
        let window = try window(for:app.processIdentifier)
        let snapshot = snapshot(window, computer:original.computer)
        if original.isCalculatorSidebar, CFEqual(window.node, original.window.node),
           !snapshot.complete, !snapshot.items.contains(where: \.isCalculatorSidebar) {
            throw WindowNotReady()
        }
        guard let live = snapshot.items.first(where: { CFEqual($0.node, original.node) }),
              live.window.app == app, CFEqual(live.window.node, original.window.node),
              live.window.title == original.window.title, live.identifier == original.identifier,
              live.title == original.title, live.role == original.role, live.value == original.value,
              // Empty fields may first expose the zero-length selection on focus.
              live.value == "" || live.selection == original.selection else {
            throw ControlError("窗口、控件内容或选区已改变，请重新查看。")
        }
        return (snapshot, live)
    }

    func revalidatePress(_ original: DeskItem) throws -> DeskItem {
        try current(original.window)
        let (_, live) = try resolve(original)
        guard original.canPress, live.canPress, live.rect == original.rect,
              live.rect != nil, live.window.app.isActive else {
            throw ControlError("原按钮已移动或不可用，请重新发出指令。")
        }
        return live
    }

    func perform(_ element: DeskItem, text: String? = nil, requireUniqueButton: Bool = false) async throws -> String? {
        func validate(_ target: DeskItem) throws {
            if let reason = target.restriction { throw ControlError(reason) }
            if let text {
                guard target.canWrite, !text.isEmpty, !text.contains("\0") else { throw ControlError("此处无法安全插入文字。") }
            } else if !target.canPress { throw ControlError("此控件不支持点击。") }
        }
        try validate(element)
        let app = element.window.app
        var (before, live) = try resolve(element)
        try validate(live)
        if !app.isActive {
            guard text != nil else { throw ControlError("目标应用已切换，未点击。") }
            try Task.checkCancellation()
            guard app.activate(options: []) else { throw ControlError("无法激活目标应用。") }
            for _ in 0..<12 where !app.isActive { try await Task.sleep(nanoseconds: 30_000_000) }
            guard app.isActive else { throw ControlError("目标应用未在前台，已停止。") }
            (before, live) = try resolve(element)
            try validate(live)
        }
        if text != nil && live.node.read(["AXFocused"])["AXFocused"] as? Bool != true {
            try Task.checkCancellation()
            guard app.isActive,
                  live.node.dispatch({ AXUIElementSetAttributeValue(live.node, kAXFocusedAttribute as CFString, kCFBooleanTrue) }) == .success else {
                throw ControlError("无法聚焦输入框。")
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            (before, live) = try resolve(element)
            try validate(live)
        }
        guard app.isActive, trusted else { throw ControlError("目标应用或授权已改变，已停止。") }
        let result: AXError
        var expected: String?
        if let text, let write = live.writeAttribute, let value = live.value {
            guard live.node.read(["AXFocused"])["AXFocused"] as? Bool == true else { throw ControlError("输入框已失去焦点。") }
            expected = (value as NSString).replacingCharacters(in: live.selection ?? NSRange(location: 0, length: 0), with: text)
            try Task.checkCancellation()
            result = live.node.dispatch { AXUIElementSetAttributeValue(live.node, write as CFString, text as CFString) }
        } else {
            guard text == nil && live.canPress else { throw ControlError("控件不可用。") }
            guard live.rect == element.rect else { throw ControlError("按钮位置已改变，请重新查看。") }
            if requireUniqueButton {
                guard before.complete, live.canPressByName, live.role == "AXButton",
                      before.items.filter({ $0.title == live.title }).count == 1 else {
                    throw ControlError("无法再次确认按钮名称唯一，已停止。")
                }
            }
            if live.isCalculatorSidebar {
                before = snapshot(live.window, computer:live.computer, toolbarOnly:true)
            }
            try current(element.window)
            result = live.node.dispatch { AXUIElementPerformAction(live.node, kAXPressAction as CFString) }
        }
        guard result == .success || result == .cannotComplete else {
            throw ControlError("系统未确认操作，结果未知（\(result.rawValue)），请查看目标窗口。")
        }

        // A timeout does not establish non-delivery. Retry observation only.
        for delay in live.isCalculatorSidebar ? [160, 280, 500, 850, 1300, 1800] : [160, 280] {
            try await Task.sleep(for: .milliseconds(delay))
            guard app.isActive, !app.isTerminated, trusted else { break }
            if let window = try? window(for:app.processIdentifier),
               let change = readback(live, expected:expected, before:before,
                                     after:snapshot(window,computer:element.computer,toolbarOnly:live.isCalculatorSidebar)) {
                return change
            }
        }
        return nil
    }

    private func readback(_ live: DeskItem, expected: String?, before: DeskSnapshot, after: DeskSnapshot) -> String? {
        let items = after.items.filter { CFEqual($0.window.node, live.window.node) }
        let current = items.first { CFEqual($0.node, live.node) && $0.role == live.role }
        if live.isCalculatorSidebar, expected == nil {
            // Calculator can replace the AX node while animating the sidebar.
            let old = before.items.filter(\.isCalculatorSidebar)
            let new = items.filter(\.isCalculatorSidebar)
            guard old.count == 1, CFEqual(old[0].node, live.node), old[0].title == live.title,
                  new.count == 1, new[0].window.app == live.window.app,
                  new[0].canPress, new[0].title != live.title,
                  CFEqual(new[0].node, live.node) || (before.complete && after.complete) else { return nil }
            return "按钮已从「\(live.title)」变为「\(new[0].title)」。"
        }
        if let expected {
            guard expected != live.value else { return nil }
            if current?.value == expected { return "已核对输入框，文字已插入。" }
            if current == nil, live.focusedSearch, let search = items.first(where: \.focusedSearch),
               search.role == live.role, search.identifier == live.identifier, search.value == expected {
                return "已核对搜索框，内容与预期一致。"
            }
            return nil
        }
        if let current {
            if live.title != current.title { return "按钮已从「\(live.title)」变为「\(current.title)」。" }
            if let value = current.value, value != live.value {
                return "「\(live.title)」的值已变为「\(value.prefix(100))」。"
            }
        }
        if !before.items.contains(where: \.focusedSearch), items.contains(where: \.focusedSearch) {
            return "点击后搜索框已获得焦点。"
        }
        for item in items where item.role == "AXStaticText" {
            guard let old = before.items.first(where: { $0.role == item.role && CFEqual($0.node, item.node) }) else { continue }
            if old.title != item.title {
                return "点击后观察到「\(old.title)」变为「\(item.title)」。"
            }
            if let value = item.value, value != old.value {
                return "点击后观察到「\(item.title)」的值变为「\(value.prefix(100))」。"
            }
        }
        return nil
    }

    func highlight(_ element: DeskItem) throws {
        clearHighlight()
        let (_, live) = try resolve(element)
        guard let rect = live.rect, let top = NSScreen.screens.first?.frame.maxY else {
            throw ControlError("无法定位此控件。")
        }
        let frame = CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height).insetBy(dx: -4, dy: -4)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.transient, .fullScreenAuxiliary]
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.borderColor = NSColor.systemTeal.cgColor
        panel.contentView?.layer?.borderWidth = 3
        panel.contentView?.layer?.cornerRadius = 8
        panel.orderFrontRegardless()
        overlay = panel
        dismiss = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 2_400_000_000) } catch { return }
            self?.clearHighlight()
        }
    }

    func clearHighlight() {
        dismiss?.cancel()
        dismiss = nil
        overlay?.orderOut(nil)
        overlay = nil
    }
}

struct ComputerView {
    let pid: pid_t
    let jpeg: Data
    let labels: [String]
    let controlsComplete: Bool
    var controls: [ComputerControl] {
        items.map { item in
            let center = item.rect.flatMap { rect -> CGPoint? in
                let visible = rect.intersection(bounds)
                guard !visible.isEmpty else { return nil }
                return CGPoint(x:(visible.midX - bounds.minX) / bounds.width,
                               y:(visible.midY - bounds.minY) / bounds.height)
            }
            return ComputerControl(title:item.title, role:item.role, canPressByName:item.canPressByName, center:center)
        }
    }
    var windowTitle: String { window.title }
    var bounds: CGRect { window.bounds }
    fileprivate let window: DeskWindow
    let windowID: CGWindowID
    fileprivate let items: [DeskItem]
    fileprivate let focused: AXUIElement?
    fileprivate let image: CGImage

    fileprivate func sample(_ point: CGPoint) -> Data? {
        let x = (point.x-bounds.minX) * CGFloat(image.width) / bounds.width
        let y = (point.y-bounds.minY) * CGFloat(image.height) / bounds.height
        guard let patch = image.cropping(to:CGRect(x:x-18,y:y-18,width:36,height:36).integral) else { return nil }
        return NSBitmapImageRep(cgImage:patch).representation(using:.png,properties:[:])
    }

    fileprivate func control(_ target: ComputerTarget) throws -> DeskItem? {
        guard case .id(let id) = target else { return nil }
        guard id > 0, id <= items.count else { throw DeskError("控件编号无效。") }
        let item = items[id-1]
        if let reason = item.restriction { throw DeskError(reason) }
        return item
    }
}

private extension DeskItem {
    func label(focus: AXUIElement?) -> String {
        let kind = ["AXButton":"按钮","AXStaticText":"文本","AXCheckBox":"复选框","AXLink":"链接",
                    "AXTextField":"输入框","AXTextArea":"编辑区","AXSearchField":"搜索框","AXRadioButton":"单选框",
                    "AXPopUpButton":"菜单","AXComboBox":"组合框","AXDisclosureTriangle":"展开"][role] ?? role
        let focused = focus.map { CFEqual(node,$0) } ?? false
        let text = title.split(whereSeparator:\.isWhitespace).joined(separator:" ")
        var label = kind + " " + String(text.prefix(60))
        if let value, canWrite, !value.isEmpty, value != title { label += " " + value.prefix(48) }
        if ["AXCheckBox","AXRadioButton"].contains(role) { label += value == "1" ? " [选中]" : " [未选]" }
        if focused { label += " [聚焦]" }
        if restriction != nil { label += " [禁用]" }
        return label
    }
}

extension Desktop {
    private func activeWindow(_ pid: pid_t) throws -> DeskWindow {
        let w = try window(for:pid)
        guard w.app.isActive, !w.app.isTerminated, Self.taskApps.contains(w.app.bundleIdentifier ?? ""),
              w.node.read(["AXSheets"])["AXSheets"].map({ ($0 as? [AXUIElement])?.isEmpty ?? true }) ?? true
        else { throw DeskError("请切到可操作的前台应用并关闭对话框。") }
        return w
    }

    private func current(_ w: DeskWindow) throws {
        try Task.checkCancellation()
        let live = try activeWindow(w.app.processIdentifier)
        guard live.app == w.app, CFEqual(live.node,w.node), w.bounds == live.bounds, w.title == live.title
        else { throw ComputerStale() }
    }

    private func focus(_ pid: pid_t) throws -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        guard let node = app.read(["AXFocusedUIElement"]).element("AXFocusedUIElement") else { return nil }
        try Self.checkNode(node, action:false)
        return node
    }

    @discardableResult private static func checkNode(_ node: AXUIElement, action: Bool) throws -> AXUIElement? {
        let attrs = node.read(["AXRole","AXSubrole","AXProtectedContent","AXTitle","AXDescription",
                               "AXIdentifier","AXPlaceholderValue","AXEnabled","AXHidden","AXParent"])
        let identity = ["AXRole","AXSubrole","AXTitle","AXDescription","AXIdentifier","AXPlaceholderValue"]
            .map(attrs.text).joined(separator:" ").lowercased()
        let role = attrs.text("AXRole")
        guard !role.isEmpty, !identity.contains("secure"), !sensitive.contains(where:identity.contains),
              attrs["AXProtectedContent"] as? Bool != true, attrs["AXHidden"] as? Bool != true,
              role != "AXSheet", attrs.text("AXSubrole") != "AXSystemDialog" else {
            throw DeskError("目标不可访问或可能包含受保护信息。")
        }
        if action {
            let value = role == "AXStaticText" ? node.read(["AXValue"]).text("AXValue") : ""
            guard attrs["AXEnabled"] as? Bool != false, !blocked(identity+" "+value,subrole:attrs.text("AXSubrole"))
            else { throw DeskError("已阻止敏感操作或不可用控件。") }
        }
        return attrs.element("AXParent")
    }

    func agentView(pid: pid_t) async throws -> ComputerView {
        let w = try activeWindow(pid)
        _ = try focus(pid)
        try Screen.authorize()
        let list = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        let matches = list.windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0 &&
                $0.frame.equalTo(w.bounds)
        }
        guard matches.count == 1, let screen = matches.first else { throw DeskError("无法唯一匹配前台窗口与屏幕画面。") }
        try current(w)
        let config = SCStreamConfiguration()
        let scale = min(2,900/max(w.bounds.width,w.bounds.height))
        config.width = max(1,Int((w.bounds.width*scale).rounded()))
        config.height = max(1,Int((w.bounds.height*scale).rounded()))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:screen),configuration:config)
        try current(w)
        guard let jpeg = NSBitmapImageRep(cgImage:image).representation(using:.jpeg,properties:[.compressionFactor:0.86])
        else { throw DeskError("无法准备目标窗口画面。") }
        let focused = try focus(pid)
        let snapshot = snapshot(w,computer:true)
        let items = snapshot.items
        try current(w)
        return ComputerView(pid:pid,jpeg:jpeg,labels:items.map { $0.label(focus:focused) },
                            controlsComplete:snapshot.complete,window:w,windowID:screen.windowID,items:items,focused:focused,image:image)
    }

    func agentNeedsReview(_ action:ComputerAction, in view:ComputerView) throws -> Bool {
        switch action {
        case .click(let target):
            return try view.control(target)?.canPress != true
        case .scroll(_,let n):
            guard n != 0, (-1000...1000).contains(n) else { throw DeskError("滚动距离无效。") }
            return false
        case .hover: return false
        case .doubleClick, .drag: return true
        case .key(let key):
            guard ComputerInput.keys[key] != nil else { throw DeskError("不支持此按键。") }
            return true
        case .type(let text):
            guard !text.isEmpty, text.utf16.count <= 2048, !text.contains("\0") else { throw DeskError("输入文本无效。") }
            return true
        default: throw DeskError("该指令不属于桌面动作。")
        }
    }

    private func checkHit(_ point: CGPoint, target: DeskItem?, view:ComputerView) throws {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success,
              var node = hit else { throw ComputerStale() }
        var matched = target == nil
        for _ in 0..<48 {
            if let target, CFEqual(target.node,node) { matched = true }
            if CFEqual(node,view.window.node), matched { return }
            var pid: pid_t = 0
            guard AXUIElementGetPid(node,&pid) == .success, pid == view.pid,
                  let parent = try Self.checkNode(node,action:true) else { break }
            node = parent
        }
        throw ComputerStale()
    }

    func agentPerform(_ action:ComputerAction, in view:ComputerView, confirmed:Bool, requireUniqueButton:Bool = false) async throws -> String? {
        guard try !agentNeedsReview(action,in:view) || confirmed else { throw DeskError("请先核对本次操作。") }
        try current(view.window)
        if case .click(let target) = action, let item = try view.control(target), item.canPress {
            return try await perform(item,requireUniqueButton:requireUniqueButton)
        }
        switch action {
        case .key, .type:
            guard let old = view.focused, let live = try focus(view.pid), CFEqual(live,old) else { throw ComputerStale() }
            try Self.checkNode(live,action:true)
            let field = view.items.first { CFEqual($0.node,live) }
            if case .type(let text) = action {
                guard let field, field.canWrite else { throw DeskError("请先聚焦可写入的普通输入框。") }
                return try await perform(field,text:text)
            }
            guard case .key(let key) = action else { return nil }
            if key == "return" || key == "space" {
                guard let field, field.canWrite,
                      field.focusedSearch || field.role == "AXTextArea" || field.role == "AXComboBox"
                else { throw DeskError("无法确认按键不会触发提交操作。") }
            }
            try current(view.window)
            try ComputerInput.key(key,pid:view.pid)
            return nil
        default: break
        }

        let fresh = try await agentView(pid:view.pid)
        try current(view.window)
        guard view.windowID == fresh.windowID else { throw ComputerStale() }
        func resolvePoint(_ target:ComputerTarget) throws -> CGPoint {
            let item = try view.control(target)
            let point = try target.location(in:view.bounds,controls:view.items.map(\.rect))
            if let item {
                guard let updated = fresh.items.first(where:{ CFEqual($0.node,item.node) }),
                      updated.title == item.title, updated.role == item.role,
                      updated.restriction == nil, updated.rect == item.rect else { throw ComputerStale() }
            }
            if view.jpeg != fresh.jpeg {
                guard let sample = view.sample(point), sample == fresh.sample(point) else { throw ComputerStale() }
            }
            try checkHit(point,target:item,view:fresh)
            return point
        }
        let start:CGPoint, end:CGPoint?
        switch action {
        case .hover(let target), .click(let target), .doubleClick(let target), .scroll(let target,_):
            start = try resolvePoint(target)
            end = nil
        case .drag(let from,let to):
            start = try resolvePoint(from)
            end = try resolvePoint(to)
        default: throw DeskError("未知桌面动作。")
        }
        try current(view.window)
        try await ComputerInput.pointer(action,from:start,to:end) {
            try Task.checkCancellation()
            guard view.window.app.isActive, self.trusted else { throw DeskError("已终止拖动。") }
        }
        return nil
    }
}

extension Desktop {
    func setCalculatorSidebar(_ goal: CalculatorSidebar, pid: pid_t) async throws -> String {
        let window = try activeWindow(pid)
        guard window.app.bundleIdentifier == LaunchTarget.calculator.bundleID else { throw ComputerStale() }
        let toolbar = snapshot(window,computer:true,toolbarOnly:true)
        let toggles = toolbar.items.filter(\.isCalculatorSidebar)
        try current(window)
        guard toolbar.complete, toggles.count == 1, let toggle = toggles.first, toggle.canPress else {
            throw DeskError("无法确认计算器边栏的状态，未点击。")
        }
        guard toggle.title == goal.button else { return goal.result + "无需点击。" }
        guard try await perform(toggle) != nil else { throw DeskError("无法核实边栏变化，已停止且不会重试。") }
        return goal.result
    }
}
