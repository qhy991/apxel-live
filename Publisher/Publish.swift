import AppKit
import ApplicationServices

extension CreatorPage {
    func review(_ job:PublishJob, _ plan: Appointment) throws -> Field {
        let d=job.draft
        guard location.path == Self.composer, signedIn(job.account) else { throw DeskError("发布页面或账号变化。") }
        guard heading?.value == d.title, let body=editor?.value, Draft.normalized(body)==Draft.normalized(d.body) else {
            throw DeskError("标题或正文回读不一致。")
        }
        guard labels.contains("\(d.images.count)/18"), items.filter({ $0.role == "AXButton" && $0.name == "图片编辑器说明" }).count==d.images.count,
              labels.contains("1/\(d.images.count)") || d.images.count == 1,
              !labels.contains(where: { s in ["上传中","上传失败","上传错误","重新上传","发布失败","超出字数"].contains(where:{s.hasPrefix($0)}) }) else {
            throw DeskError("图片数量、封面或上传状态不符。")
        }
        guard let preview=labels.firstIndex(of:"笔记预览"), labels[preview...].contains(d.title),
              labels[preview...].contains(where: {Draft.normalized($0).hasPrefix(String(Draft.normalized(d.body).prefix(20)))}) else {
            throw DeskError("预览区未核实。")
        }
        try verifyOptions(plan)
        let actions = items.filter { $0.role == "AXButton" && $0.enabled && ["发布","定时发布"].contains($0.name) }
        guard labels.contains("公开可见"), actions.count == 1, let publish = actions.first
        else { throw DeskError("未能核实公开可见及唯一发布入口。") }
        if case .immediate = plan.time, publish.name != "发布" {
            throw DeskError("找不到立即发布按钮。")
        }
        return publish
    }

    func calendar(for job: PublishJob) -> CalendarPlan {
        var counts = [String:Int]()
        var slots = Set<String>()
        for label in labels {
            for match in label.matches(of: #/([0-9]{4}-[0-9]{2}-[0-9]{2})(?:\s+([0-9]{2}:[0-9]{2}))?/#) {
                let day = String(match.1)
                counts[day, default:0] += 1
                if let time = match.2 { slots.insert(day + " " + time) }
            }
        }
        return CalendarPlan(jobs:job.folder.deletingLastPathComponent(),account:job.account,
                            observed:counts, observedSlots:slots)
    }
}

@MainActor struct Publication {
    let job:PublishJob
    let chrome:CreatorChrome
    let brain:PublisherBrain
    func run(_ request: PublicationRequest, infra: Bool) throws {
        guard !FileManager.default.fileExists(atPath:job.marker.path) else { throw DeskError("此压缩包已尝试发布，禁止重发。") }
        try job.verify()
        try chrome.route(CreatorPage.manager)
        let manager = try chrome.read(CreatorPage.manager,account:job.account) {
            $0.contains("已发布") && $0.contains("审核中") && ($0.contains("暂无笔记") || $0.labels.contains(where:{$0.range(of:#"\d{4}-\d{2}-\d{2}"#,options:.regularExpression) != nil}))
        }
        guard !manager.contains(job.draft.title) else { throw DeskError("笔记管理中已有同名笔记，停止。") }
        logStep("MANAGER verified account and recent titles")
        let calendar = manager.calendar(for:job)
        guard let time = try calendar.resolve(request) else {
            try job.save("waiting_slot")
            return
        }
        let plan = Appointment(time:time, infra:infra)
        logStep("PLAN time=\(time) infra=\(infra)")
        try chrome.startImages(account:job.account,brain:brain)
        try job.verify()
        try job.save("choosing_images")
        try chrome.attach(job.draft)
        try job.save("uploading")
        try chrome.fill(job)
        try job.save("configuring",plan)
        try chrome.configure(job,plan:plan)
        try job.save("checking_preview",plan)
        var pendingCheck = ""
        let ready = try chrome.read(CreatorPage.composer,account:job.account,timeout:12) { page in
            do {
                _ = try page.review(job,plan)
                return true
            } catch {
                if pendingCheck != error.localizedDescription {
                    pendingCheck = error.localizedDescription
                    logStep("PREVIEW pending \(pendingCheck)")
                }
                return false
            }
        }
        let submit = try ready.review(job,plan).name
        let options = ready.items.filter { $0.role == "AXButton" && $0.enabled && ["暂存离开",submit].contains($0.name) }.map(\.name)
        guard options.count == 2, options.contains("暂存离开") else { throw DeskError("操作列表不完整。") }
        try job.save("verified",plan)
        let goal: String
        switch time {
        case .scheduled(let slot): goal = "用户要求定时发布这篇图文，已设置北京时间 \(slot)。"
        case .immediate: goal = "用户要求立即发布这篇图文，已确认定时发布关闭。"
        }
        let decision = try brain.choose(goal:goal + "已核对账号、内容和群聊要求。请选择提交按钮。",options:options)
        guard decision == submit else { throw DeskError("本机模型未选择提交发布。") }
        try job.verify()
        guard let latest = try chrome.page([CreatorPage.composer]) else { throw DeskError("发布页已变更。") }
        let button = try latest.review(job,plan)
        guard button.name == decision else { throw DeskError("提交按钮发生变化。") }
        let submittedAt = Date()
        try calendar.requireAvailable(time, now:submittedAt)
        try chrome.guardFocus()
        try Data(job.folder.lastPathComponent.utf8).write(to:job.marker,options:.withoutOverwriting)
        try job.save("submitting",plan,at:submittedAt)
        try chrome.click(button.el) {
            if case .immediate(let day) = time, CalendarPlan.day(Date()) != day {
                throw DeskError("北京时间已跨日，未点击发布。请核对提交记录。")
            }
        }
        try verifyReceipt(plan,submittedAt:submittedAt)
    }
    func verifyReceipt(_ plan:Appointment, submittedAt: Date) throws {
        let until = ProcessInfo.processInfo.systemUptime + 25
        var success = false
        while ProcessInfo.processInfo.systemUptime < until {
            if let page = try chrome.page([CreatorPage.success,CreatorPage.composer,CreatorPage.manager]) {
                if page.location.path == CreatorPage.manager { break }
                if case .immediate = plan.time, page.location.path == CreatorPage.success && page.contains("定时成功") {
                    throw DeskError("立即发布返回定时回执，请核对笔记管理，禁止重发。")
                }
                if page.location.path == CreatorPage.success && (page.contains("发布成功") || page.contains("定时成功")) ||
                    page.location.path == CreatorPage.composer && page.location.query?.contains("published=true")==true && page.heading==nil {
                    success = true
                    if case .scheduled = plan.time { try job.save("accepted",plan) }
                    break
                }
                if page.contains("发布失败") { throw DeskError("平台提示发布失败，未重试。") }
            }
            pause(0.32)
        }
        if success { pause(5.4) }
        if try chrome.page([CreatorPage.manager]) == nil {
            guard success || (try? chrome.page([CreatorPage.success])) != nil else {
                throw DeskError("未取得发布回执。请在笔记管理核实，禁止重新发布。")
            }
            try chrome.route(CreatorPage.manager)
        }
        let page=try chrome.read(CreatorPage.manager,account:job.account,timeout:24) { $0.contains(job.draft.title) }
        let matches=page.labels.filter { $0.contains(job.draft.title) }
        guard matches.count==1 else { throw DeskError("列表中无法唯一核对笔记。") }
        switch plan.time {
        case .scheduled(let slot):
            let matched = matches[0].contains(slot)
            logStep("MANAGER listed timeMatched=\(matched) scheduledLabel=\(matches[0].contains("定时"))")
            guard success || matched else { throw DeskError("笔记管理未核实预约时间。请核对，禁止重新提交。") }
            try job.save(matched ? "scheduled" : "listed",plan)
        case .immediate:
            guard success else {
                throw DeskError("无法确认立即发布的回执，请核对笔记管理，禁止重发。")
            }
            try page.verifyImmediateListing(title:job.draft.title)
            try job.save("listed",plan,at:submittedAt)
        }
    }
}

struct ApxelPublisher {
    @MainActor private static func authorize() throws {
        if AXIsProcessTrusted() { return }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
        logStep("ACCESS awaiting_accessibility")
        _ = try waitUntil(600,"需要给 Apxel Live 开启辅助功能。尚未提交。") { AXIsProcessTrusted() ? true:nil }
        logStep("ACCESS granted")
        pause(5)
    }

    @MainActor static func run(_ args: [String]) {
        do {
            let jobs=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Apxel Publisher/Jobs",isDirectory:true)
            if args.count == 2, args[0] == "--check-publish-now", !args[1].isEmpty {
                let day = try CalendarPlan(jobs:jobs,account:args[1]).validatedImmediateDay()
                logStep("AVAILABLE \(day)")
                return
            }
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            if args == ["--authorize"] {
                try authorize()
                logStep("ACCESS ready")
                return
            }
            guard (args.count == 3 && ["--schedule", "--revise-title"].contains(args[0])) ||
                  (args.count == 4 && args[0] == "--publish-now"), !args[2].isEmpty
            else { throw DeskError("发布任务参数不完整。") }
            let folder=URL(fileURLWithPath:args[1],isDirectory:true).standardizedFileURL
            guard folder.deletingLastPathComponent().path == jobs.path, folder.resolvingSymlinksInPath().path == folder.path,
                  folder.lastPathComponent.hasPrefix("job.") else { throw DeskError("非本机任务。") }
            let lock = open(jobs.appendingPathComponent("active.lock").path,O_RDWR|O_CREAT,0o600)
            guard lock>=0 && flock(lock,LOCK_EX|LOCK_NB)==0 else { throw DeskError("已有发布任务正在进行。") }
            defer { close(lock) }
            let job = try PublishJob.load(folder,account:args[2])
            if args[0] == "--revise-title" {
                let change = try TitleRevision.read(for:job)
                try authorize()
                try TitleEditor(job:job,chrome:CreatorChrome()).run(change)
                return
            }
            guard !FileManager.default.fileExists(atPath:job.marker.path) else { throw DeskError("本素材曾尝试提交，禁止重复发布。") }
            guard let decision = try InfraDecision.load(for:job) else { throw DeskError("本机模型尚未完成分类。") }
            guard let receipt = try JSONSerialization.jsonObject(with: Data(contentsOf:job.receipt)) as? [String:Any],
                  receipt["account"] as? String == job.account, receipt["sourceDigest"] as? String == job.draft.sourceDigest
            else { throw DeskError("任务账号或素材不一致。") }
            let request: PublicationRequest = args[0] == "--publish-now" ? .immediate(day:args[3]) : .nextSlot
            guard try CalendarPlan(jobs:jobs,account:job.account).resolve(request) != nil else {
                try job.save("waiting_slot")
                return
            }
            if !AXIsProcessTrusted() {
                try job.save("awaiting_accessibility")
                if case .immediate = request { throw DeskError("需要给 Apxel Live 开启辅助功能。尚未提交。") }
                try authorize()
            }
            guard let session = CGSessionCopyCurrentDictionary() as? [String:Any],
                  session["CGSSessionScreenIsLocked"] as? Bool != true else {
                try job.save("waiting_unlock")
                if case .immediate = request { throw DeskError("请先解锁 Mac 并重新确认立即发布。尚未提交。") }
                return
            }
            try job.save("starting_browser")
            let brain=PublisherBrain()
            defer { brain.close() }
            let publisher=Publication(job:job,chrome:try CreatorChrome(),brain:brain)
            try publisher.run(request, infra:decision.infra)
            logStep("APXEL FINISHED")
        } catch {
            logStep("APXEL STOP: "+error.localizedDescription)
            exit(1)
        }
    }
}
