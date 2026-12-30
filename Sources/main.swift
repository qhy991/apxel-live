import AppKit
import Carbon
import Combine
import SwiftUI

private enum Shortcut: UInt32, CaseIterable {
    case panel = 1, hold
    static let signature: OSType = 0x41505844
    var keyCode: UInt32 { UInt32(self == .panel ? kVK_ANSI_J : kVK_Space) }
    var label: String { self == .panel ? "⌃⌥J" : "⌃⌥空格" }
}

final class FloatingDesk: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func boundedOrigin(_ point: NSPoint, height: CGFloat, on screen: NSScreen) -> NSPoint {
        let visible = screen.visibleFrame
        return NSPoint(x:max(visible.minX,min(point.x,visible.maxX-frame.width)),
                       y:min(visible.maxY-height,max(point.y,visible.minY)))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased(),
           let action = ["c":"copy:", "x":"cut:", "v":"paste:", "a":"selectAll:", "z":"undo:"][key],
           let editor = firstResponder as? NSTextView {
            return editor.tryToPerform(NSSelectorFromString(action), with:nil)
        }
        return super.performKeyEquivalent(with:event)
    }
}

@MainActor
final class DeskApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let state = Desk()
    let panel = FloatingDesk(contentRect:NSRect(x:0,y:0,width:480,height:320),
        styleMask:[.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
    lazy var host = NSHostingView(rootView:PanelView(desk:state))
    private var status: NSStatusItem?
    private var updates: AnyCancellable?
    private var keys = [Shortcut:EventHotKeyRef]()
    private var pressed = Set<Shortcut>()
    private var hotHandler: EventHandlerRef?
    private var monitors = [Any]()
    private var lastEscape = -2.0
    private var sizing = false
    private let positionKey = "panelTopLeft"
    var positions = UserDefaults.standard
    private var layoutOrigin: NSPoint?
    private var lastMotion: NSPoint?
    private var mode: String { CommandLine.arguments.dropFirst().first ?? "" }

    func applicationDidFinishLaunching(_ n: Notification) {
        state.panel = panel
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.title = Desk.panelTitle
        panel.acceptsMouseMovedEvents = true
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        updates = state.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.scheduleLayout() }
        }
        size()
        if !mode.hasPrefix("--check") || mode == "--check-voice-ax" || mode == "--check-minicpm-ax" {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(activated(_:)), name:NSWorkspace.didActivateApplicationNotification, object:nil)
        }
        if mode.hasPrefix("--check-computer") {
            Task { await checkComputer() }
            return
        }
        if ["--check", "--check-voice-post", "--check-panel", "--check-ocr", "--check-image", "--check-minicpm", "--check-minicpm-ax", "--check-voice", "--check-voice-ax", "--check-live"].contains(mode) {
            if mode == "--check-live" { registerShortcuts() }
            Task { await check() }
            return
        }
        panel.delegate = self
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status = item
        PublishingMenu.statusItem = item
        item.button?.image = NSImage(systemSymbolName:"waveform.badge.mic", accessibilityDescription:Desk.panelTitle)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseUp,.rightMouseUp])
        registerShortcuts()
        let inputs: NSEvent.EventTypeMask = [.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown,
                                              .otherMouseDown, .scrollWheel, .leftMouseDragged]
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: inputs, handler: { [weak self] e in
            if self?.takeover(e) == true { return nil }
            return e
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: inputs, handler: { [weak self] e in
            _ = self?.takeover(e)
        }) { monitors.append(monitor) }
    }

    private func registerShortcuts() {
        var events = [kEventHotKeyPressed,kEventHotKeyReleased].map {
            EventTypeSpec(eventClass:OSType(kEventClassKeyboard), eventKind:UInt32($0))
        }
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == Shortcut.signature, let shortcut = Shortcut(rawValue:id.id) else {
                return OSStatus(eventNotHandledErr)
            }
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated { (NSApp.delegate as? DeskApp)?.shortcut(shortcut, down:down) }
            return noErr
        }, events.count, &events, nil, &hotHandler)
        var hints = [Desk.panelTitle], unavailable = [String]()
        for shortcut in Shortcut.allCases {
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature:Shortcut.signature, id:shortcut.rawValue)
            if result == noErr,
               RegisterEventHotKey(shortcut.keyCode, UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &key) == noErr,
               let key {
                keys[shortcut] = key
                hints.append(shortcut.label + (shortcut == .hold ? " 按住说话" : " 显示浮窗"))
            } else {
                unavailable.append(shortcut.label)
            }
        }
        state.holdShortcutAvailable = keys[.hold] != nil
        if !unavailable.isEmpty {
            let warning = unavailable.joined(separator:"、") + " 不可用，请用菜单栏图标和麦克风。"
            hints.append(warning)
            state.shortcutWarning = warning
        }
        status?.button?.toolTip = hints.joined(separator:"\n")
    }

    private func shortcut(_ key: Shortcut, down: Bool) {
        if down {
            guard pressed.insert(key).inserted else { return }
            switch key {
            case .panel: toggle()
            case .hold:
                show()
                state.beginHold()
            }
        } else if pressed.remove(key) != nil, key == .hold {
            state.endHold()
        }
    }

    func scheduleLayout() {
        guard !sizing else { return }
        sizing = true
        DispatchQueue.main.async { [weak self] in
            self?.sizing = false
            self?.size()
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard panel.isVisible, panel.frame.origin != layoutOrigin else { return }
        layoutOrigin = panel.frame.origin
        let point = NSPoint(x:panel.frame.minX, y:panel.frame.maxY)
        positions.set(NSStringFromPoint(point), forKey:positionKey)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { scheduleLayout() }

    func size() {
        host.invalidateIntrinsicContentSize()
        let height = ceil(host.intrinsicContentSize.height)
        guard height > 1 else { return }
        let anchor = positions.string(forKey:positionKey).map(NSPointFromString)
        let savedScreen = anchor.flatMap { point in NSScreen.screens.first { $0.frame.contains(point) } }
        guard let screen = savedScreen ?? NSScreen.main else { return }
        let origin: NSPoint
        if let anchor, savedScreen != nil {
            origin = NSPoint(x:anchor.x,y:anchor.y-height)
        } else {
            origin = NSPoint(x:screen.visibleFrame.maxX-panel.frame.width-16,y:screen.visibleFrame.minY+16)
        }
        let frame = NSRect(origin:panel.boundedOrigin(origin,height:height,on:screen),
                           size:NSSize(width:panel.frame.width,height:height))
        layoutOrigin = frame.origin
        if frame != panel.frame {
            panel.setFrame(frame,display:panel.isVisible)
            panel.invalidateShadow()
        }
    }

    @objc func activated(_ event:Notification) { state.retarget() }
    @objc func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            for (title,action) in [("显示 " + Desk.panelTitle,#selector(show)),
                                   ("移到右下角",#selector(resetPosition))] {
                let item = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
                item.target = self
            }
            let publishing = NSMenu(title:"小红书发布")
            for entry in PublishingMenu.items {
                let item = publishing.addItem(withTitle:entry.title,action:#selector(publishCommand(_:)),keyEquivalent:"")
                item.representedObject = entry
                item.target = self
            }
            menu.addItem(withTitle:publishing.title,action:nil,keyEquivalent:"").submenu = publishing
            menu.addItem(.separator())
            menu.addItem(withTitle:"退出",action:#selector(terminateDesk),keyEquivalent:"").target = self
            if let b = status?.button { menu.popUp(positioning:nil,at:NSPoint(x:0,y:b.bounds.height),in:b) }
        } else if panel.isVisible { state.hide() } else { show() }
    }
    @objc private func publishCommand(_ item:NSMenuItem) {
        guard state.native == nil else { return }
        (item.representedObject as? PublishingMenu.Item)?.run()
    }
    @objc func resetPosition() {
        positions.removeObject(forKey:positionKey)
        size()
        if !panel.isVisible { show() }
    }
    @objc func terminateDesk() { state.quit() }
    @objc func show() {
        state.retarget()
        state.expanded = true
        state.focusTick += 1
        size()
        panel.makeKeyAndOrderFront(nil)
        scheduleLayout()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag:Bool) -> Bool { show(); return true }
    private func takeover(_ e:NSEvent) -> Bool {
        guard NSApp.modalWindow == nil, panel.isVisible || state.watching else { return false }
        if e.cgEvent?.getIntegerValueField(.eventSourceUserData) == 0x4150584C {
            lastMotion = nil
            return false
        }
        if e.type == .mouseMoved {
            let point = NSEvent.mouseLocation
            defer { lastMotion = point }
            if state.phase == .executing && (hypot(e.deltaX,e.deltaY) > 5 ||
                    lastMotion.map({ hypot(point.x-$0.x,point.y-$0.y) > 5 }) == true) { state.stop() }
        } else if e.type == .keyDown, e.keyCode == kVK_Escape, !e.isARepeat {
            if e.timestamp - lastEscape <= 0.7 { state.hide() }
            else { state.stop() }
            lastEscape = e.timestamp
            return true
        } else if state.computerMode, state.phase == .executing,
                  e.type == .keyDown || e.window !== panel {
            state.stop()
        }
        return false
    }

    func applicationWillTerminate(_ notification:Notification) {
        state.shutdown()
        for key in keys.values { UnregisterEventHotKey(key) }
        if let hotHandler { RemoveEventHandler(hotHandler) }
        for token in monitors { NSEvent.removeMonitor(token) }
    }
}
signal(SIGPIPE, SIG_IGN)
MainActor.assumeIsolated {
    let args = Array(CommandLine.arguments.dropFirst())
    switch args.first {
    case "--preview-zip":
        Task { @MainActor in await LinkPost.command(args) }
        dispatchMain()
    case "--preview-link", "--resume-link":
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        Task { @MainActor in await LinkPost.command(args) }
        application.run()
        return
    case "--prepare-publish":
        ApxelPrepare.run(Array(args.dropFirst()))
        return
    case "--schedule", "--publish-now", "--check-publish-now", "--revise-title", "--authorize":
        if !PublishingMenu.canPublish && args.first != "--authorize" {
            logStep("预览测试版不允许操作发布队列。")
            exit(1)
        }
        ApxelPublisher.run(args)
        return
    default: break
    }
    let application = NSApplication.shared
    let owner = DeskApp()
    application.setActivationPolicy(.accessory)
    application.delegate = owner
    withExtendedLifetime(owner) { application.run() }
}
