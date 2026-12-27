import Foundation

protocol GeminiNode {
    var role: String { get }
    var name: String { get }
    var caption: String { get }
}

enum GeminiTurn: Equatable {
    case awaitingPrompt
    case generating
    case ready(index: Int, stem: String)

    static func acknowledgement(_ skill: String) -> String {
        "已读取原文，已使用 \(skill)"
    }

    private static func isPrompt(_ item: some GeminiNode) -> Bool {
        item.role == "AXButton" && ["Copy prompt","复制提示","复制提示词"].contains(item.name)
    }

    private static func isStreaming(_ item: some GeminiNode) -> Bool {
        item.role == "AXButton" && ["Stop response","Stop generating","停止生成","停止回答"].contains(item.name)
    }

    static func canContinue(_ fields: [some GeminiNode]) -> Bool {
        fields.contains(where: isPrompt) && !fields.contains(where: isStreaming)
    }

    static func match(_ fields: [some GeminiNode], stem: String, continuing: Bool, requiredSkill: String?) throws -> Self {
        let prompts = fields.indices.filter { isPrompt(fields[$0]) }
        guard let prompt = prompts.last else { return .awaitingPrompt }
        guard continuing || prompts.count == 1 else { throw DeskError("此对话有其他问题，未选取附件。") }
        func isEnd(_ item: some GeminiNode) -> Bool {
            item.role == "AXButton" && ["Copy response","复制回答","复制回复"].contains(item.name)
        }
        let prefix = fields[..<prompt]
        let start = max(prefix.lastIndex(where: isEnd) ?? -1, prompts.dropLast().last ?? -1) + 1
        if prefix[..<start].contains(where: { $0.caption.contains(stem) }) {
            throw DeskError("本次提问后出现了其他问题，已停止下载。")
        }
        guard prefix[start...].contains(where: { $0.role != "AXTextArea" && $0.caption.contains(stem) }) else {
            return .awaitingPrompt
        }
        let tail = fields[(prompt + 1)...]
        if fields.contains(where: isStreaming) { return .generating }
        guard let end = tail.firstIndex(where: isEnd) else { return .generating }
        guard end == tail.lastIndex(where: isEnd) else { throw DeskError("无法确认本次 Gemini 回答。") }
        let reply = tail[..<end]
        let text = reply.filter { $0.role == "AXStaticText" }.map(\.name).joined()
            .filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: "，")
        guard !text.contains(#/(?:无法|未能|没有|没能|未)(?:直接|成功|实际)?(?:读取|访问|使用|打开|获取)/#) else {
            throw DeskError("Gemini 报告无法读取原文或使用 Skill，已停止。")
        }
        if let skill = requiredSkill {
            let expected = continuing ? acknowledgement(skill).filter { !$0.isWhitespace } : skill
            guard text.contains(expected) else {
                throw DeskError("Gemini 未明确确认读到原文并使用所选 Skill，已停止。")
            }
        }
        var archive: Self?
        for index in reply.indices where reply[index].role == "AXLink" {
            let name = reply[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
            let file = name.replacing(#/^(?:Download|下载)\s*/#, with: "").replacing(#/(?i)\.zip$/#, with: "")
            guard file.hasSuffix("_cards") || (continuing && name.lowercased().hasSuffix(".zip")) else { continue }
            guard archive == nil else { throw DeskError("同一回答有多个图文包，无法自动选择。") }
            guard !continuing || file == stem else { throw DeskError("附件名称与本次请求不一致，已停止下载。") }
            archive = .ready(index: index, stem: file)
        }
        guard let archive else { throw DeskError("Gemini 已结束回答，但未提供可核对的图文 ZIP。请查看原会话。") }
        return archive
    }
}
