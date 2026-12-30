import Foundation

@main struct PostCommandChecks {
    static func main() throws {
        for phrase in ["Apxel，把最新一篇小红书发出去。","把最新一篇小红书发出去",
                       "立即发布最新一篇","把下载目录里最新的一篇笔记立即发布到小红书。"] {
            precondition(Intent.requestsLatestPost(phrase),phrase)
        }
        for phrase in ["别把最新一篇小红书发出去","你把最新一篇小红书发出去了吗？",
                       "明天把最新一篇小红书发出去","帮我把最新一篇小红书发到微博"] {
            precondition(!Intent.requestsLatestPost(phrase),phrase)
        }
        let edit = PostCommand.parse("等一下，标题里加上 Mini C P M。")
        precondition(edit == .include("MiniCPM"))
        let revised = try edit.title(from:"MoE架构如何支持实时多模态？")
        precondition(revised == "MiniCPM 如何支持实时多模态？")
        let repeated = try edit.title(from:revised)
        precondition(repeated == revised)
        precondition(PostCommand.parse("把标题换成「模型怎么边听边说？」") == .replace("模型怎么边听边说？"))
        precondition(PostCommand.parse("先别发") == .pause)
        precondition(PostCommand.parse("取消发布") == .cancel)
        precondition(PostCommand.parse("继续发布") == .resume)
        precondition(PostCommand.parse("确认发布，三 七。") == .approve("37"))
        for text in ["不要确认发布37","确认发布37吗？","确认发布","确认发布37取消","确认发布 3","确认发布 370","取消发布37"] {
            if case .approve = PostCommand.parse(text) { fatalError(text) }
        }
        let own = "我正在核对标题。"
        for text in ["确认发布37",own,"我正在核对","确认发布37，等一等"] {
            precondition(!LocalSpeech.permitsOverlap(text,prompt:own,interruption:true))
        }
        precondition(LocalSpeech.permitsOverlap("等一下",prompt:own,interruption:true))
        precondition(LocalSpeech.permitsOverlap("标题改成模型怎么边听边说",prompt:own,interruption:true))
        print("PASS spoken publishing intents, exclusions, title spelling, length, commands, echo")
    }
}
