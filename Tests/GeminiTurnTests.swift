import Foundation

@main struct GeminiTurnTests {
    struct Node: GeminiNode {
        let role, name: String
        var caption: String { name }
    }

    static func main() throws {
        let skill = "xhs-tech-canvas", stem = "apxel_example_cards"
        func button(_ label: String) -> Node { Node(role: "AXButton", name: label) }
        func text(_ value: String) -> Node { Node(role: "AXStaticText", name: value) }
        func link(_ name: String) -> Node { Node(role: "AXLink", name: name) }
        func match(_ page: [Node], continuing: Bool = true) throws -> GeminiTurn {
            try GeminiTurn.match(page, stem: stem, continuing: continuing, requiredSkill: skill)
        }
        func rejects(_ page: [Node], continuing: Bool = true) throws {
            do { _ = try match(page, continuing: continuing) }
            catch is DeskError { return }
            fatalError("Accepted an ambiguous turn")
        }
        let old = [text("old"), button("Copy prompt"), text(skill), link("old_cards.zip"), button("Copy response")]
        let ask = [text(stem + ".zip"), button("复制提示词")]
        let archive = link("下载 " + stem + ".zip"), end = button("复制回答")
        let confirmation = text("已读取原文，已使用 xhs-tech-canvas")
        let current = ask + [confirmation, archive, end]
        let history = old + current
        precondition(!GeminiTurn.canContinue([] as [Node]))
        precondition(!GeminiTurn.canContinue(old + [button("Stop generating")]))
        precondition(GeminiTurn.canContinue(old))
        let waiting = try match(old)
        precondition(waiting == .awaitingPrompt)
        let typed = try match(old + [Node(role: "AXTextArea", name: stem)])
        precondition(typed == .awaitingPrompt)
        let incomplete = try match(old + ask + [archive])
        precondition(incomplete == .generating)
        let streaming = try match(history + [button("停止生成")])
        precondition(streaming == .generating)
        let ready = try match(history)
        precondition(ready == .ready(index: history.count - 2, stem: stem))
        try rejects(history + old)
        try rejects(history + current)
        try rejects(old + ask + [archive, end, text(skill)])
        try rejects(old + ask + [confirmation, end, archive])
        try rejects(ask + [text(skill), archive, end])
        try rejects(ask + [text("我未使用 xhs-tech-canvas，无法读取这条 X 帖子，按旧素材制作"), archive, end])
        try rejects(ask + [confirmation, text("但未能打开原文"), archive, end])
        let split = try match(ask + [text("已读取原文, 已使用"), text(skill), archive, end])
        precondition(split == .ready(index: 4, stem: stem))
        try rejects(ask + [confirmation, link("old_cards.zip"), end])
        try rejects(ask + [confirmation, archive, link("extra.zip"), end])
        try rejects(ask + [confirmation, text("无法读取原文"), archive, end])
        try rejects(history, continuing: false)
        let fresh = try match(ask + [text(skill), link("old_cards.zip"), end], continuing: false)
        precondition(fresh == .ready(index: 3, stem: "old_cards"))
        print("Gemini turn selection checks passed")
    }
}
