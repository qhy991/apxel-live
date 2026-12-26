import AppKit
import Carbon
import Combine
import SwiftUI

final class FloatingDesk: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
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
final class DeskApp: NSObject, NSApplicationDelegate {
    let state = Desk()
    let panel = FloatingDesk(contentRect:NSRect(x:0,y:0,width:480,height:320),
        styleMask:[.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
    lazy var host = NSHostingView(rootView:PanelView(desk:state))
    private var status: NSStatusItem?
    private var updates: AnyCancellable?
    private var key: EventHotKeyRef?
    private var hotHandler: EventHandlerRef?
    private var monitors = [Any]()
    private var lastEscape = -2.0
    private var sizing = false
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
        panel.title = "Apxel Desk MiniCPM"
        panel.acceptsMouseMovedEvents = true
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        updates = state.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.scheduleLayout() }
        }
        size(center:true)
        if ["--check", "--check-ocr", "--check-studio", "--check-minicpm", "--check-minicpm-ax"].contains(mode) {
            Task { await check(studio:mode == "--check-studio") }
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status = item
        item.button?.image = NSImage(systemSymbolName:"waveform.badge.magnifyingglass", accessibilityDescription:"Apxel Desk MiniCPM")
        item.button?.toolTip = "Apxel Desk MiniCPM  ⌃⌥M"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseUp,.rightMouseUp])
        NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(activated(_:)), name:NSWorkspace.didActivateApplicationNotification, object:nil)
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? DeskApp)?.toggle() }
            return noErr
        }, 1, &event, nil, &hotHandler)
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_M), UInt32(controlKey | optionKey),
            EventHotKeyID(signature:0x41505844,id:1),GetApplicationEventTarget(),0,&key)
        if result != noErr { item.button?.toolTip = "Apxel Desk · 快捷键已被占用"; state.title = "快捷键已被占用，请使用菜单栏图标。" }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown,.mouseMoved], handler: { [weak self] e in
            if self?.takeover(e) == true { return nil }
            return e
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown,.mouseMoved], handler: { [weak self] e in
            _ = self?.takeover(e)
        }) { monitors.append(monitor) }
        show()
    }

    func scheduleLayout() {
        guard !sizing else { return }
        sizing = true
        DispatchQueue.main.async { [weak self] in
            self?.sizing = false
            self?.size(center:false)
        }
    }

    func size(center: Bool) {
        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
        host.invalidateIntrinsicContentSize()
        let height = ceil(host.intrinsicContentSize.height)
        guard height > 1 else { return }
        let x = center ? visible.midX - 240 : panel.frame.minX
        let top = center ? visible.maxY - 16 : min(panel.frame.maxY,visible.maxY)
        let frame = NSRect(x:max(visible.minX,min(x,visible.maxX-480)),y:max(visible.minY,top-height),width:480,height:height)
        if frame != panel.frame {
            panel.setFrame(frame,display:true)
            panel.invalidateShadow()
        }
    }

    @objc func activated(_ event:Notification) {
        if let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { state.frontChanged(app) }
    }
    @objc func toggle() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            for (title,action) in [("显示 Apxel Desk MiniCPM",#selector(show)),("退出",#selector(terminateDesk))] {
                let item = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
                item.target = self
            }
            if let b = status?.button { menu.popUp(positioning:nil,at:NSPoint(x:0,y:b.bounds.height),in:b) }
        } else if panel.isVisible && state.expanded { state.hide() } else { show() }
    }
    @objc func terminateDesk() { state.quit() }
    @objc func show() {
        state.retarget()
        state.expanded = true
        state.focusTick += 1
        panel.makeKeyAndOrderFront(nil)
        scheduleLayout()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag:Bool) -> Bool { show(); return true }
    private func takeover(_ e:NSEvent) -> Bool {
        guard panel.isVisible || state.watching else { return false }
        if e.type == .mouseMoved {
            let point = NSEvent.mouseLocation
            defer { lastMotion = point }
            if state.phase == .executing, let before = lastMotion, hypot(point.x-before.x,point.y-before.y) > 5 { state.stop() }
        } else if e.keyCode == kVK_Escape, !e.isARepeat {
            if e.timestamp - lastEscape <= 0.7 { state.hide() }
            else { state.stop() }
            lastEscape = e.timestamp
            return true
        }
        return false
    }

    func applicationWillTerminate(_ notification:Notification) {
        state.shutdown()
        if let key { UnregisterEventHotKey(key) }
        if let hotHandler { RemoveEventHandler(hotHandler) }
        for token in monitors { NSEvent.removeMonitor(token) }
    }
}
signal(SIGPIPE, SIG_IGN)
MainActor.assumeIsolated {
    let application = NSApplication.shared
    let owner = DeskApp()
    application.setActivationPolicy(.accessory)
    application.delegate = owner
    withExtendedLifetime(owner) { application.run() }
}
