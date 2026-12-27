import CoreGraphics

protocol ComposerControl {
    var role: String { get }
    var name: String { get }
    var enabled: Bool { get }
    var bounds: CGRect? { get }
}

extension Array where Element: ComposerControl {
    func imageTab(in viewport: CGRect) -> Element? {
        let tabs = filter { item in
            guard item.role == "AXStaticText", item.name == "上传图文", item.enabled,
                  let box = item.bounds else { return false }
            return viewport.contains(CGPoint(x: box.midX, y: box.midY))
        }
        return tabs.count == 1 ? tabs.first : nil
    }

    func submitButton(for time: PublicationTime) -> Element? {
        let buttons = filter { $0.role == "AXButton" && $0.enabled }
        let actions = buttons.filter { $0.name == "发布" || $0.name == "定时发布" }
        guard buttons.filter({ $0.name == "暂存离开" }).count == 1,
              actions.count == 1, let submit = actions.first else { return nil }
        if case .immediate = time, submit.name != "发布" { return nil }
        return submit
    }
}
