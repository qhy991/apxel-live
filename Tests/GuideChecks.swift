// From the repository root:
// mkdir -p build
// swiftc -swift-version 5 -target arm64-apple-macosx14.0 -warnings-as-errors Sources/{Actions,ActionCard,Calculation,ComputerAction,ComputerAgent,ComputerSurface,Desk,Desktop,Inference,Media,MiniTask,VisualGrounding}.swift Tests/GuideChecks.swift -o build/check-guide
// build/check-guide --check-guide
import AppKit

enum PublishingMenu {
    static func publishLatest() { fatalError("Guided command reached the publisher") }
}

@main struct GuideChecks {
    @MainActor static func main() throws {
        let jpeg = try ActionCard.jpeg(labels:["继续"], app:"练习")
        let button = ComputerControl(title:"继续", role:"AXButton", canPressByName:true,
                                     center:CGPoint(x:0.75,y:0.25))
        func rendered(_ target: ComputerTarget) -> Data? {
            ComputerPrompt.preview(jpeg, for:.click(target), controls:[button])?.tiffRepresentation
        }
        let marked = rendered(.id(1))
        precondition(marked != nil && marked == rendered(.point(750,250)))
        precondition(marked != rendered(.id(2)))
        let (prompt, count) = ComputerPrompt.command(goal:String(repeating:"看",count:450),
            history:Array(repeating:String(repeating:"核",count:66),count:5),
            labels:Array(repeating:String(repeating:"长",count:45),count:40), app:"练习")
        precondition(prompt.unicodeScalars.count <= 1500 && count > 0 && count < 40)
        let desk = Desk()
        desk.toggleComputerMode()
        precondition(desk.computerMode && !desk.guideOnly)
        desk.guideOnly = true
        desk.example("立即发布最新一篇")
        precondition(desk.phase == .review && desk.reviewLabel == "开始引导")
        desk.guideOnly = false
        precondition(desk.guideOnly)
        desk.receiveVoice(Data(), hint:"立即发布最新一篇")
        precondition(desk.phase == .review && desk.reviewLabel == "开始引导")
        desk.stop()
        precondition(desk.canResumeComputer)
        desk.resumeComputer()
        precondition(desk.phase == .review && desk.reviewLabel == "开始引导")
        desk.stop()
        desk.guideOnly = false
        precondition(!desk.canResumeComputer && desk.computerMode && !desk.guideOnly)
        desk.example("打开计算器")
        precondition(desk.phase == .review && desk.reviewLabel == "确认执行")
        desk.stop()
        print("Desk typed/voice publish isolation, mode lock, pause, resume and mode clear passed")
    }
}
