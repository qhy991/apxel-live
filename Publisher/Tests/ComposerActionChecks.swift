import Foundation

@main struct ComposerActionChecks {
    private struct Item: ComposerControl, Equatable {
        let name: String
        var role = "AXButton"
        var enabled = true
        var bounds: CGRect?
    }

    static func main() {
        let window = CGRect(x: 100, y: 20, width: 900, height: 600)
        let frame = CGRect(x: 140, y: 50, width: 80, height: 30)
        let tab = Item(name: "上传图文", role: "AXStaticText", bounds: frame)
        let other = [
            Item(name: "上传图文", role: "AXStaticText", bounds: frame.offsetBy(dx: -200, dy: 0)),
            Item(name: "上传图文", role: "AXStaticText", enabled: false, bounds: frame),
            Item(name: "上传图文", role: "AXStaticText"),
            Item(name: "上传图文", bounds: frame),
            Item(name: "上传视频", role: "AXStaticText", bounds: frame)
        ]
        precondition(other.imageTab(in: window) == nil)
        precondition((other + [tab]).imageTab(in: window) == tab)
        precondition([tab, tab].imageTab(in: window) == nil)
        let pixel = Item(name: "上传图文", role: "AXStaticText", bounds: CGRect(x: 480, y: 481, width: 1, height: 1))
        precondition((other + [tab, pixel]).imageTab(in: window) == tab)

        let now = PublicationTime.immediate(day: "2026-12-27")
        let later = PublicationTime.scheduled("2026-12-28 12:00")
        let save = Item(name: "暂存离开")
        let publish = Item(name: "发布")
        let schedule = Item(name: "定时发布")
        let toggle = Item(name: "定时发布", role: "AXStaticText")
        precondition([save, toggle, publish].submitButton(for: now) == publish)
        precondition([save, schedule].submitButton(for: now) == nil)
        precondition([save, publish].submitButton(for: later) == publish)
        precondition([schedule, toggle, save].submitButton(for: later) == schedule)
        for time in [now, later] {
            for invalid in [[publish], [save, toggle], [save, publish, schedule],
                            [save, publish, publish], [save, save, publish],
                            [save, Item(name: "发布", enabled: false)],
                            [save, Item(name: "立即发布")]] {
                precondition(invalid.submitButton(for: time) == nil)
            }
        }
        print("PASS image tab visibility, unique enabled controls, immediate and scheduled labels")
    }
}
