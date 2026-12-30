import Foundation

// Only ask for proposals. Never dispatch actions or submit a draft.
func logStep(_ message: String) { print(message) }

@main @MainActor struct OmniChecks {
    static func checkDialogue() async throws {
        let engine = Inference()
        defer { engine.cancel() }
        let goal = "问屏幕，当前选中了什么颜色？只回答颜色。"
        let first = try ActionCard.jpeg(labels:["已选蓝色","返回"],app:"练习")
        let answer = try await engine.plan(first, prompt:ScreenAnswer.prompt(goal,previous:nil,pid:2,window:3))
        guard answer.contains("蓝") else { throw DeskError("第一次回答有误 " + answer) }
        let previous = ScreenAnswer(pid:2,window:3,question:goal,answer:answer)
        let second = try ActionCard.jpeg(labels:["已选红色","返回"],app:"练习")
        let follow = try ScreenAnswer.prompt("追问，上一次选中了什么颜色，现在选中了什么颜色？只按先后回答两种颜色。",
                                             previous:previous,pid:2,window:3)
        let reply = try await engine.plan(second,prompt:follow)
        guard let blue = reply.firstIndex(of:"蓝"), let red = reply.firstIndex(of:"红"), blue < red else {
            throw DeskError("第二次回答有误 " + reply)
        }
    }

    static func checkPlanner() async throws {
        let engine = Inference()
        defer { engine.cancel() }
        for (id, buttons) in [(1, ["显示选项","查看帮助","返回"]), (3, ["返回","查看帮助","显示选项"])] {
            let image = try ActionCard.jpeg(labels:buttons, app:"练习")
            let (prompt,count) = ComputerPrompt.command(goal:"请把更多选项显示出来，然后选择蓝色",
                history:[], labels:buttons.map{"按钮 "+$0}, app:"练习")
            let reply = try await engine.plan(image,prompt:prompt)
            guard try ComputerAction.parse(reply,count:count) == .click(.id(id)) else {
                throw DeskError("错误的动作 \(reply)")
            }
        }
        let final = try ActionCard.jpeg(labels:["已选蓝色","返回"],app:"练习")
        let (prompt,count) = ComputerPrompt.command(goal:"选择蓝色",
            history:["上次提示：点击选择蓝色，结果未知，请根据新画面核对。"],labels:["文本 已选蓝色","按钮 返回"],app:"练习")
        let done = try await engine.plan(final,prompt:prompt)
        guard try ComputerAction.parse(done,count:count) == .done("已选蓝色") else {
            throw DeskError("未确认完成 \(done)")
        }
    }

    static func checkMenu(_ fixtures: URL) async throws {
        let engine = Inference()
        defer { engine.cancel() }
        let calc = try Data(contentsOf: fixtures.appendingPathComponent("calc.wav"))
        let stop = try Data(contentsOf: fixtures.appendingPathComponent("stop.wav"))
        for (expected, labels) in [
            ("1", ["打开计算器","打开日历","打开备忘录","打开浏览器"]),
            ("3", ["打开日历","打开备忘录","打开计算器","打开浏览器"])
        ] {
            let jpeg = try ActionCard.jpeg(labels: labels, app: "练习", voice: true)
            let number = try await engine.plan(jpeg, prompt:"图里打开计算器对应的编号是什么？只输出一个数字。")
            guard number == expected else { throw DeskError("图像选择错误，收到 \(number)") }
            for (wav, goal) in [(calc, expected), (stop, "0")] {
                let reply: String = try await withCheckedThrowingContinuation { continuation in
                    engine.voice(wav, image: jpeg) { update in
                        switch update {
                        case .partial: break
                        case .failed(let error): continuation.resume(throwing: DeskError(error))
                        case .done(let result): continuation.resume(returning: result)
                        }
                    }
                }
                guard reply == goal else { throw DeskError("语音应选 \(goal)，收到 \(reply)") }
            }
        }
    }

    static func checkDraft() throws {
        let publisher = PublisherBrain()
        defer { publisher.close() }
        for (expected, title, body) in [
            (true, "推理时显存怎么省", "推理服务把重复的前缀保存在 KV 缓存里。让多个请求共享前缀，减少显存占用。"),
            (false, "周日的散步路线", "从公园南门出发，沿湖走到咖啡店。路上用 AI 修图软件调了一下照片的颜色。")
        ] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at:folder, withIntermediateDirectories:false)
            defer { try? FileManager.default.removeItem(at:folder) }
            let cover = folder.appendingPathComponent("cover.jpg")
            try ActionCard.jpeg(labels:[title], app:"练习").write(to:cover)
            let draft = Draft(title:title, images:[cover.path], archive:"fixture", sourceDigest:"fixture", body:body)
            let job = PublishJob(folder:folder, draft:draft, fingerprint:"fixture", account:"fixture")
            guard try publisher.classify(job).infra == expected else { throw DeskError("分类错误") }
            if expected {
                let proposed = try publisher.title(explicit:"", body:body, cover:cover.path)
                guard TitleSource.wellFormed(proposed) else { throw DeskError("标题无效") }
                print("title", proposed)
            }
        }
    }

    static func main() async {
        do {
            guard CommandLine.arguments.count >= 3 else { throw DeskError("请指定 --check-menu WAV目录、--check-planner - 或 --check-draft -") }
            let profile = MiniCPMProfile.preferred
            print("profile", profile.label)
            try profile.requireReady()
            switch CommandLine.arguments[1] {
            case "--check-dialogue": try await checkDialogue()
            case "--check-planner": try await checkPlanner()
            case "--check-menu": try await checkMenu(URL(fileURLWithPath:CommandLine.arguments[2]))
            case "--check-draft": try checkDraft()
            default: throw DeskError("未知检查")
            }
            print("PASS", CommandLine.arguments[1])
        } catch {
            print("FAIL", error.localizedDescription)
            exit(1)
        }
    }
}
