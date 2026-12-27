import Foundation

struct TitleSource {
    let author: String
    let material: String
    private let names: Set<String>
    private let figures: Set<String>

    init(explicit: String, body: String) {
        author = explicit.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = String(author.unicodeScalars.prefix(180))
        material = title + "\n" + String(body.unicodeScalars.prefix(849 - title.unicodeScalars.count))
        names = Self.identifiers(material)
        figures = Self.numbers(material)
    }

    private static func identifiers(_ text: String) -> Set<String> {
        Set(text.lowercased().matches(of: #/[a-z][a-z0-9]*(?:[._-][a-z0-9]+)*/#).map { String($0.output) })
    }

    private static func numbers(_ text: String) -> Set<String> {
        let figures = text.lowercased().matches(of: #/\p{Nd}+(?:\.\p{Nd}+)*(?:\h*(?:[%％]|倍|项|次|个|万|亿|毫秒|秒|分钟|小时|[a-z]+))?|[零一二两三四五六七八九十百千万亿]+(?:倍|项|次|秒|小时)/#)
        return Set(figures.map { String($0.output.filter { !$0.isWhitespace }) })
    }

    static func wellFormed(_ text: String) -> Bool {
        guard (1...20).contains(text.utf16.count), text.contains(where: \.isLetter),
              text.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil,
              !text.hasPrefix("标题"), !text.contains("#"),
              text.firstMatch(of: #/^[^\p{L}\p{N}]*(?:第[一二三四五六七八九十0-9]+(?:章|节|部分)|[0-9一二三四五六七八九十]+\s*(?:[、)）:：]|[.．](?!\p{Nd})))/#) == nil,
              text.firstMatch(of: #/全胜|吊打|碾压|炸裂|震惊|封神|史上最/#) == nil
        else { return false }
        return true
    }

    func accepts(_ text: String) -> Bool {
        guard Self.wellFormed(text), text.count >= 6, text.contains(#/\p{Han}{2}/#),
              text.firstMatch(of: #/(研究|综述|研究进展|深度解析|全面解读|技术分析)[。！？!?]*$/#) == nil,
              text.firstMatch(of: #/必看|必收藏|一文看懂|太强了|绝绝子|不看后悔|颠覆认知/#) == nil,
              Self.numbers(text).isSubset(of: figures) else { return false }
        for claim in text.matches(of: #/亲测|实测|我.*?(?:试|测|跑|复现|用)[过了]?/#) {
            if !material.contains(claim.output) { return false }
        }

        let terms = Self.identifiers(text)
        guard terms.isSubset(of: names) else { return false }
        if terms.contains(where: { $0.count >= 3 }) { return true }

        let topic = text.replacing(#/为什么|怎么|到底|什么|这个|一个|可以|我们|如何/#, with: " ")
        return topic.matches(of: #/(?=(\p{Han}{2}))/#).contains { material.contains($0.output.1) }
    }
}
