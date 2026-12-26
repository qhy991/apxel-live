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
        try verifyOptions(slot:plan.slot, infra:plan.infra)
        let actions = items.filter { $0.role == "AXButton" && $0.enabled && ["发布","定时发布"].contains($0.name) }
        guard labels.contains("公开可见"), actions.count == 1, let publish = actions.first
        else { throw DeskError("未能核实公开可见及唯一发布入口。") }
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
    func run(infra: Bool) throws {
        guard !FileManager.default.fileExists(atPath:job.marker.path) else { throw DeskError("此压缩包已尝试发布，禁止重发。") }
        try job.verify()
        try chrome.route(CreatorPage.manager)
        let manager = try chrome.read(CreatorPage.manager,account:job.account) {
            $0.contains("已发布") && $0.contains("审核中") && ($0.contains("暂无笔记") || $0.labels.contains(where:{$0.range(of:#"\d{4}-\d{2}-\d{2}"#,options:.regularExpression) != nil}))
        }
        guard !manager.contains(job.draft.title) else { throw DeskError("笔记管理中已有同名笔记，停止。") }
        logStep("MANAGER verified account and recent titles")
        let calendar = manager.calendar(for:job)
        guard let slot = try calendar.next() else {
            try job.save("waiting_slot")
            return
        }
        let plan = Appointment(slot:slot, infra:infra)
        logStep("PLAN time=\(slot) infra=\(infra)")
        try chrome.startImages(account:job.account,brain:brain)
        try job.verify()
        try job.save("choosing_images")
        try chrome.attach(job.draft)
        try job.save("uploading")
        try chrome.fill(job)
        try job.save("configuring",plan)
        try chrome.configure(job,slot:slot,infra:infra)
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
        let decision = try brain.choose(goal:"用户要求把这篇图文提交给平台定时发布。已核对账号、内容、群聊要求和定时开关，已设置北京时间 \(slot)。请选择提交按钮。",options:options)
        guard decision == submit else { throw DeskError("本机模型未选择提交定时发布。") }
        try job.verify()
        guard let latest = try chrome.page([CreatorPage.composer]) else { throw DeskError("发布页已变更。") }
        let button = try latest.review(job,plan)
        guard button.name == decision else { throw DeskError("提交按钮发生变化。") }
        try calendar.requireAvailable(slot)
        try chrome.guardFocus()
        try Data(job.folder.lastPathComponent.utf8).write(to:job.marker,options:.withoutOverwriting)
        try job.save("submitting",plan)
        try chrome.click(button.el)
        try verifyReceipt(plan)
    }
    func verifyReceipt(_ plan:Appointment) throws {
        let until = ProcessInfo.processInfo.systemUptime + 25
        var success = false
        while ProcessInfo.processInfo.systemUptime < until {
            if let page = try chrome.page([CreatorPage.success,CreatorPage.composer,CreatorPage.manager]) {
                if page.location.path == CreatorPage.manager { break }
                if page.location.path == CreatorPage.success && (page.contains("发布成功") || page.contains("定时成功")) ||
                    page.location.path == CreatorPage.composer && page.location.query?.contains("published=true")==true && page.heading==nil {
                    success = true
                    try job.save("accepted",plan)
                    break
                }
                if page.contains("发布失败") { throw DeskError("平台提示发布失败，未重试。") }
            }
            pause(0.32)
        }
        if success { pause(5.4) }
        if try chrome.page([CreatorPage.manager]) == nil {
            guard success || (try? chrome.page([CreatorPage.success])) != nil else {
                throw DeskError("未取得定时回执。请在笔记管理核实，禁止重新发布。")
            }
            try chrome.route(CreatorPage.manager)
        }
        let page=try chrome.read(CreatorPage.manager,account:job.account,timeout:24) { $0.contains(job.draft.title) }
        let matches=page.labels.filter { $0.contains(job.draft.title) }
        guard matches.count==1 else { throw DeskError("列表中无法唯一核对笔记。") }
        let matched = matches[0].contains(plan.slot)
        logStep("MANAGER listed timeMatched=\(matched) scheduledLabel=\(matches[0].contains("定时"))")
        guard success || matched else { throw DeskError("笔记管理未核实预约时间。请核对，禁止重新提交。") }
        try job.save(matched ? "scheduled" : "listed",plan)
    }
}

@main struct ApxelPublisher {
    @MainActor static func authorize() throws {
        if AXIsProcessTrusted() { return }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
        logStep("ACCESS awaiting_accessibility")
        _ = try waitUntil(600,"需要给 Apxel Publisher 开启辅助功能。尚未提交。") { AXIsProcessTrusted() ? true:nil }
        logStep("ACCESS granted")
        pause(5)
    }

    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        do {
            let args=CommandLine.arguments
            if args.count == 1 {
                let inbox = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Apxel/待发布")
                try FileManager.default.createDirectory(at:inbox,withIntermediateDirectories:true)
                NSWorkspace.shared.open(inbox)
                return
            }
            if args.count == 2, args[1] == "--authorize" {
                try authorize()
                logStep("ACCESS ready")
                return
            }
            guard args.count == 4 && ["--schedule", "--revise-title"].contains(args[1]), !args[3].isEmpty else { throw DeskError("请把要定时发布的 ZIP 放进主目录下的 Apxel/待发布 文件夹。") }
            let folder=URL(fileURLWithPath:args[2],isDirectory:true).standardizedFileURL
            let jobs=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Apxel Publisher/Jobs",isDirectory:true)
            guard folder.deletingLastPathComponent().path == jobs.path, folder.resolvingSymlinksInPath().path == folder.path,
                  folder.lastPathComponent.hasPrefix("job.") else { throw DeskError("非本机任务。") }
            let lock = open(jobs.appendingPathComponent("active.lock").path,O_RDWR|O_CREAT,0o600)
            guard lock>=0 && flock(lock,LOCK_EX|LOCK_NB)==0 else { throw DeskError("已有发布任务正在进行。") }
            defer { close(lock) }
            let job = try PublishJob.load(folder,account:args[3])
            if args[1] == "--revise-title" {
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
            if !AXIsProcessTrusted() {
                try job.save("awaiting_accessibility")
                try authorize()
            }
            if let session = CGSessionCopyCurrentDictionary() as? [String:Any], session["CGSSessionScreenIsLocked"] as? Bool == true {
                try job.save("waiting_unlock")
                return
            }
            if try CalendarPlan(jobs: jobs, account: job.account).next() == nil {
                try job.save("waiting_slot")
                return
            }
            try job.save("starting_browser")
            let brain=PublisherBrain()
            defer { brain.close() }
            let publisher=Publication(job:job,chrome:try CreatorChrome(),brain:brain)
            try publisher.run(infra:decision.infra)
            logStep("APXEL FINISHED")
        } catch {
            logStep("APXEL STOP: "+error.localizedDescription)
            exit(1)
        }
    }
}
