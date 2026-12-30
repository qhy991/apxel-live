// swiftc -swift-version 5 -target arm64-apple-macosx14.0 -whole-module-optimization -warnings-as-errors Sources/{Actions,ComputerAction,ComputerAgent,ComputerSurface,Desktop,Inference,Media,PublishingSpeech,VisualGrounding}.swift Tests/ComputerSequenceChecks.swift -o build/check-sequence
import AppKit

@main @MainActor struct ComputerSequenceChecks {
    static func main() throws {
        func sequence(_ text:String, _ steps:[ComputerSequence.Step], expected:String? = nil) throws {
            let parsed = try ComputerSequence(text)
            precondition(parsed?.steps == steps && parsed?.expected == expected, text)
        }
        func rejects(_ text:String) {
            do {
                _ = try ComputerSequence(text)
                preconditionFailure("应在第一个动作前停下 " + text)
            } catch {}
        }
        let safari = LaunchTarget.all.first { $0.name == "Safari" }!
        let calendar = LaunchTarget.all.first { $0.name == "日历" }!
        try sequence("打开Safari，然后按下Command+F，再输入「MiniCPM」",
                     [.open(safari),.key("cmd+f"),.type("MiniCPM")])
        try sequence("请帮我打开计算器，然后打开日历。",[.open(.calculator),.open(calendar)])
        try sequence("点击「设置」，然后点击「显示选项」，直到看到「显示」",
                     [.button("设置"),.button("显示选项")],expected:"显示")
        try sequence("打开查找框再输入「中文，English, 然后点击。再输入」",
                     [.key("cmd+f"),.type("中文，English, 然后点击。再输入")])
        try sequence("向下翻页，再向下翻页",[.key("pagedown"),.key("pagedown")])
        for original in ["打开计算器","打开Chrome，然后打开Google","问屏幕，点击「设置」会怎样","点击「显示，然后点这里」","打开计算器，显示边栏","帮我找到图标，再解释一下"] {
            let parsed = try ComputerSequence(original)
            precondition(parsed == nil,original)
        }
        for invalid in ["打开Safari，再按下Command+F，再输入未加引号", "打开Safari，再按下Return", "打开Safari，再按下Space",
                        "点击设置，然后点击「提交」", "点击「设置」，然后点击「SUBMIT」", "点击设置，输入「abc」，然后删除",
                        "打开计算器，打开日历，再做点别的", "打开Safari，输入「foo\nbar」", "打开Safari，然后按下Cmd+F？",
                        "打开计算器，再打开未知程序", "点击设置，然后点击「显示选项」，直到看到「」", "打开Safari，再按下cmd+z"] {
            rejects(invalid)
        }
        let action = ComputerControl(title:"设置",role:"AXButton",canPressByName:true)
        let other = ComputerControl(title:"显示选项",role:"AXButton",canPressByName:true)
        let blocked = ComputerControl(title:"设置",role:"AXButton",canPressByName:false)
        let missing = try ComputerAction.uniqueButton("设置",in:[other],complete:true)
        precondition(missing == nil)
        for (controls,complete) in [([action,action],true),([action],false),([blocked],true)] {
            do {
                _ = try ComputerAction.uniqueButton("设置",in:controls,complete:complete)
                preconditionFailure("不能点击不确定的按钮")
            } catch {}
        }
        let before = try ComputerAction.uniqueButton("设置",in:[action,other],complete:true)
        let after = try ComputerAction.uniqueButton("设置",in:[other,action],complete:true)
        precondition(before == .click(.id(1)) && after == .click(.id(2)))
        // Stop at the first gate. Do not run the desktop, model, or microphone.
        let agent = ComputerAgent(desktop:Desktop(),brain:Inference())
        let pid = ProcessInfo.processInfo.processIdentifier
        let goal = "打开计算器，然后打开日历"
        var preview = ""
        var failed = false
        agent.event = {
            if case .review(_,let body,_) = $0 { preview = body }
            if case .failed = $0 { failed = true }
        }
        agent.start(goal,pid:pid,guideOnly:true)
        precondition(agent.reviewGoal == goal && preview.contains("共 2 步") && preview.contains("手动操作"))
        agent.pause()
        precondition(agent.resumable && !agent.active)
        agent.resume(pid:pid+1)
        precondition(agent.resumable && failed && !agent.active)
        preview = ""
        agent.resume(pid:pid)
        precondition(agent.reviewGoal == goal && preview.contains("手动操作"))
        agent.clear()
        precondition(!agent.resumable && !agent.active)
        failed = false
        agent.start("打开Safari，然后点击「发布」",pid:pid)
        precondition(failed && !agent.resumable && !agent.active)
        agent.start(goal,pid:pid)
        precondition(agent.reviewGoal == goal && preview.contains("再确认"))
        agent.clear()
        print("Computer sequence checks passed")
    }
}
