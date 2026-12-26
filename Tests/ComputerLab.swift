import AppKit

final class Pad: NSView {
    var hit = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 121 { window?.title = "向下翻页" }
    }
    override func scrollWheel(with event: NSEvent) {
        if event.scrollingDeltaY != 0 { window?.title = "已滚动" }
    }
    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow,from:nil)
        if hit && abs(p.x-198) <= 33 && abs(p.y-133) <= 33 { window?.title = "已拖至蓝块" }
    }
    override func draw(_ dirty: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        NSColor.systemBlue.setFill()
        NSBezierPath(rect:NSRect(x:165,y:100,width:66,height:66)).fill()
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn:NSRect(x:348,y:175,width:88,height:88)).fill()
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow,from:nil)
        hit = hypot(p.x-392,p.y-219) <= 44
        print("PAD hit=\(hit) taps=\(event.clickCount) x=\(Int(p.x)) y=\(Int(p.y))")
        fflush(stdout)
        window?.title = hit ? (event.clickCount == 2 ? "已双击红圆" : "已点中红圆") : "落点错误"
    }
}

final class Lab: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:500,height:320),
                          styleMask:[.titled,.closable],backing:.buffered,defer:false)
    let status = NSTextField(labelWithString:"待选择")
    let blue = NSButton(title:"选择蓝色",target:nil,action:nil)
    func applicationDidFinishLaunching(_ n: Notification) {
        configure(pad:CommandLine.arguments.contains("--pad"),input:CommandLine.arguments.contains("--input"))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        print("LAB ready \(ProcessInfo.processInfo.processIdentifier)")
        fflush(stdout)
    }
    func configure(pad: Bool, input: Bool = false) {
        window.title = "Apxel 练习"
        window.isReleasedWhenClosed = false
        if pad {
            window.contentView = Pad(frame:NSRect(x:0,y:0,width:500,height:320))
            window.makeFirstResponder(window.contentView)
        } else if input {
            let field = NSTextField(frame:NSRect(x:50,y:142,width:400,height:36))
            field.placeholderString = "练习输入"
            window.contentView?.addSubview(field)
            window.makeFirstResponder(field)
        } else {
            let start = NSButton(title:"显示选项",target:self,action:#selector(showOptions))
            blue.target = self
            blue.action = #selector(selectBlue)
            blue.isHidden = true
            status.font = NSFont.systemFont(ofSize:24,weight:.medium)
            status.alignment = .center
            status.frame = NSRect(x:80,y:206,width:340,height:38)
            start.frame = NSRect(x:150,y:128,width:200,height:42)
            blue.frame = NSRect(x:150,y:65,width:200,height:42)
            for v in [status,start,blue] { window.contentView?.addSubview(v) }
        }
    }
    @objc func showOptions(_ button:NSButton) {
        status.stringValue = "请选择"
        button.isHidden = true
        blue.isHidden = false
        print("LAB options"); fflush(stdout)
    }
    @objc func selectBlue() {
        status.stringValue = "已选蓝色"
        status.textColor = .systemBlue
        blue.isHidden = true
        print("LAB blue"); fflush(stdout)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
}
#if !PRACTICE
@main struct LabApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = Lab()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
#endif
