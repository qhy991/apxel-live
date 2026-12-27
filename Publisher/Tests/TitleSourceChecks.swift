import Foundation

@main struct TitleSourceChecks {
    static func main() {
        let article = TitleSource(explicit: "  我的推理笔记\n", body: """
        SGLang 在长上下文下，首字延迟降低了 25%，吞吐提升 2 倍。
        GPT-Ada 如何在沙箱里搜索证明，如何避免只追求奖励？
        """)
        precondition(article.author == "我的推理笔记" && TitleSource.wellFormed(article.author))
        let long = TitleSource(explicit: String(repeating: "📌", count: 300),
                               body: String(repeating: "图", count: 900))
        precondition(long.material.unicodeScalars.count == 850)
        precondition([true, false].allSatisfy { long.prompt(retry: $0).unicodeScalars.count <= 1500 })
        precondition(article.prompt(retry: false).contains("只写一个标题"))
        precondition(article.prompt(retry: true).contains("只写两个简短问句"))
        let batch = article.candidates(from: """
        GPT-Ada神话4天被反杀？
        SGLang性能优化研究
        “为什么要用沙箱？”
        GPT-Ada怎么解题？
        """)
        precondition(batch == ["为什么要用沙箱？", "GPT-Ada怎么解题？"])
        precondition(article.candidates(from: "SGLang真能干翻GPT-Ada吗？") == ["SGLang真能超过GPT-Ada吗？"])
        precondition(article.candidates(from: "SGLang能干翻GPT-Ada").isEmpty)
        precondition(article.candidates(from: "SGLang真能干翻未提到的ModelX吗？").isEmpty)
        let comparison = TitleSource(explicit: "", body: "237行代码和AlexNet的比较")
        precondition(comparison.candidates(from: "237行代码真能干掉AlexNet？") == ["237行代码真能超过AlexNet？"])
        precondition(comparison.candidates(from: "237行代码能干掉AlexNet").isEmpty)
        precondition(TitleSource.wellFormed("237行代码真能干掉AlexNet？"))
        precondition(article.candidates(from: "SGLang是关键拼图\n在沙箱里搜索证明真够狠") == ["在沙箱里搜索证明"])
        precondition(article.candidates(from: "为什么要用沙箱？这操作真敢想！") == ["为什么要用沙箱？"])
        let isolation = TitleSource(explicit: "", body: "防范共享记忆投毒，Agent 需要强隔离沙箱。")
        precondition(!isolation.accepts("Agent沙箱隔离为何难防记忆污染"))
        precondition(isolation.accepts("Agent为什么需要沙箱？"))
        for title in ["SGLang快在哪儿？", "GPT-Ada怎么解题？", "证明怎么找更快？",
                      "为什么要用沙箱？", "别让奖励带偏了", "吞吐怎么翻了2倍？", "首字延迟怎么降了25%？"] {
            precondition(article.accepts(title), "rejected \(title)")
        }
        for title in ["🚀 2. 12 项实测全胜", "第一章 沙箱与奖励", "2.什么是沙箱？", "SGLang性能优化研究", "SGLang太强了！",
                      "SGLang我亲测过了", "我跑了SGLang", "我把SGLang跑通了", "GPT-AdaX会找证明？",
                      "GPT-Ada神话被反杀？", "SGLang快在哪儿？🎄", "你敢信？沙箱也有奖励",
                      "SGLang试了十万条数据", "SGLang吞吐多了2千倍",
                      "奖励和DeepSeek有关吗", "吞吐怎么提升了25倍", "吞吐增加了3倍", "吞吐翻了十倍", "如何学会做蛋糕？",
                      "SGLang\n真的快吗", "标题：奖励怎么给", "SGLang到底是怎么让长上下文推理更快的呢"] {
            precondition(!article.accepts(title), "accepted \(title)")
        }
        print("TitleSource checks passed")
    }
}
