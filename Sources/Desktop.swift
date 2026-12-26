import AppKit
import ApplicationServices

struct DeskSnapshot {
    let title: String
    let items: [DeskItem]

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
    var calculatorButtonIdentifier: String? {
        guard canPress, role == "AXButton", window.app.bundleIdentifier == "com.apple.calculator" else { return nil }
        return identifier
    }
    var canWrite: Bool { writeAttribute != nil }
    let rect: CGRect?
    let restriction: String?
    fileprivate let window: DeskWindow
    fileprivate let node: AXUIElement
    fileprivate let identifier: String
    fileprivate let value: String?
    fileprivate let focusedSearch: Bool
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
    func read(_ keys: [String]) -> [String: AnyObject] {
        AXUIElementSetMessagingTimeout(self, 0.045)
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(self, keys as CFArray, [], &values) == .success,
              let results = values as? [AnyObject] else { return [:] }
        return Dictionary(uniqueKeysWithValues: zip(keys, results))
    }

    func children(role: String, limit: Int) -> [AXUIElement] {
        // Layout groups can expose an incomplete AXVisibleChildren projection.
        let structural = role == "AXWindow" || role == "AXGroup" || role == "AXSplitGroup"
        let keys = structural ? [kAXChildrenAttribute, kAXVisibleChildrenAttribute]
                              : [kAXVisibleChildrenAttribute, kAXChildrenAttribute]
        for name in keys {
            var result: CFArray?
            let status = AXUIElementCopyAttributeValues(self, name as CFString, 0, limit, &result)
            if status == .success { return result as? [AXUIElement] ?? [] }
            if status != .attributeUnsupported && status != .noValue && status != .notImplemented { break }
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

    private func window(for pid: pid_t) throws -> DeskWindow {
        guard trusted else { throw ControlError("请先在系统设置中允许辅助功能。") }
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let id = app.bundleIdentifier else { throw ControlError("无法验证目标应用。") }
        let identity = (id + " " + (app.localizedName ?? "")).lowercased()
        guard !Self.sensitive.contains(where: identity.contains) else { throw ControlError("无法查看终端或敏感应用。") }
        let root = AXUIElementCreateApplication(pid)
        let windows = root.read(["AXFocusedWindow", "AXMainWindow"])
        guard let node = windows.element("AXFocusedWindow") ?? windows.element("AXMainWindow") else {
            throw ControlError("没有可读取的窗口，请切回目标应用后重试。")
        }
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
        let window = try window(for: pid)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.18
        var items = [DeskItem]()
        var queue = [(window.node, window.bounds, false)]
        var index = 0
        while index < queue.count && items.count < 90 && ProcessInfo.processInfo.systemUptime < deadline {
            let (node, bounds, web) = queue[index]
            index += 1
            let data = node.read(["AXRole", "AXSubrole", "AXIdentifier", "AXTitle", "AXDescription", "AXPlaceholderValue",
                                  "AXHidden", "AXProtectedContent", "AXPosition", "AXSize", "AXEnabled", "AXFocused"])
            let role = data.text("AXRole")
            let label = [data.text("AXTitle"), data.text("AXDescription"), data.text("AXPlaceholderValue")]
            let identity = (label + [data.text("AXIdentifier"), data.text("AXSubrole")]).joined(separator: " ").lowercased()
            guard !role.isEmpty, !role.hasPrefix("AXMenu"), role != "AXSheet",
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
                if !Self.supported.contains(window.app.bundleIdentifier ?? "") || inWeb ||
                    AXUIElementGetPid(node, &owner) != .success || owner != pid {
                    restriction = "当前应用或网页只可查看和标亮。"
                } else if data["AXEnabled"] as? Bool == false {
                    restriction = "控件已停用。"
                } else if button && (Self.unsafeActions.contains(where: (identity + " " + caption.lowercased()).contains) ||
                                ["AXCloseButton", "AXDefaultButton"].contains(data.text("AXSubrole"))) {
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
                    let item = DeskItem(title: String(caption.prefix(160)), role: role,
                        canPress: button && restriction == nil && node.pressable, rect: rect, restriction: restriction,
                        window: window, node: node, identifier: data.text("AXIdentifier"), value: value,
                        focusedSearch: search && data["AXFocused"] as? Bool == true,
                        selection: selection, writeAttribute: write)
                    if editable && data["AXFocused"] as? Bool == true { items.insert(item, at: 0) }
                    else { items.append(item) }
                }
            }
            if !button && !editable && role != "AXStaticText" && queue.count < 240 {
                let children = node.children(role: role, limit: min(80, 240 - queue.count))
                queue += children.map { ($0, rect ?? bounds, inWeb) }
            }
        }
        return DeskSnapshot(title: window.title, items: items)
    }

    private func resolve(_ original: DeskItem) throws -> (DeskSnapshot, DeskItem) {
        let app = original.window.app
        guard !app.isTerminated else { throw ControlError("目标应用已退出，请重新查看。") }
        let snapshot = try observe(pid: app.processIdentifier)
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

    func perform(_ element: DeskItem, text: String? = nil) async throws -> String? {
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
            try Task.checkCancellation()
            result = live.node.dispatch { AXUIElementPerformAction(live.node, kAXPressAction as CFString) }
        }
        guard result == .success || result == .cannotComplete else {
            throw ControlError("系统未确认操作，结果未知（\(result.rawValue)），请查看目标窗口。")
        }

        // A timeout does not establish non-delivery. Retry observation only.
        for delay in [160, 280] {
            try await Task.sleep(for: .milliseconds(delay))
            guard app.isActive, !app.isTerminated, trusted else { break }
            if let after = try? observe(pid: app.processIdentifier),
               let change = readback(live, expected: expected, before: before, after: after) {
                return change
            }
        }
        return nil
    }

    private func readback(_ live: DeskItem, expected: String?, before: DeskSnapshot, after: DeskSnapshot) -> String? {
        let items = after.items.filter { CFEqual($0.window.node, live.window.node) }
        let current = items.first { CFEqual($0.node, live.node) && $0.role == live.role }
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
