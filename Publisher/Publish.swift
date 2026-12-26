import AppKit
import ApplicationServices

extension CreatorPage {
    func review(_ job:PublishJob) throws -> Field {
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
        guard labels.contains("公开可见"), let schedule=items.firstIndex(where:{$0.name=="定时发布"}),
              items.dropFirst(schedule+1).prefix(3).contains(where:{$0.role=="AXCheckBox" && $0.value=="0"}),
              let publish=button("发布") else { throw DeskError("未能核实公开、未定时及唯一发布入口。") }
        return publish
    }
}

@MainActor struct Publication {
    let job:PublishJob
    let chrome:CreatorChrome
    let brain:PublisherBrain
    func run() throws {
        guard !FileManager.default.fileExists(atPath:job.marker.path) else { throw DeskError("此压缩包已尝试发布，禁止重发。") }
        try job.verify()
        try chrome.route(CreatorPage.manager)
        let manager = try chrome.read(CreatorPage.manager,account:job.account) {
            $0.contains("已发布") && $0.contains("审核中") && ($0.contains("暂无笔记") || $0.labels.contains(where:{$0.range(of:#"\d{4}-\d{2}-\d{2}"#,options:.regularExpression) != nil}))
        }
        guard !manager.contains(job.draft.title) else { throw DeskError("笔记管理中已有同名笔记，停止。") }
        logStep("MANAGER verified account and recent titles")
        try chrome.startImages(account:job.account,brain:brain)
        try job.verify()
        try job.save("choosing_images")
        try chrome.attach(job.draft)
        try job.save("uploading")
        try chrome.fill(job)
        try job.save("checking_preview")
        var pendingCheck = ""
        let ready = try chrome.read(CreatorPage.composer,account:job.account,timeout:12) { page in
            do {
                _ = try page.review(job)
                return true
            } catch {
                if pendingCheck != error.localizedDescription {
                    pendingCheck = error.localizedDescription
                    logStep("PREVIEW pending \(pendingCheck)")
                }
                return false
            }
        }
        let suggestions=ready.labels.filter{ ["暂存离开","发布","定时发布","添加地点","获取封面建议"].contains($0) }
        var known=Set<String>()
        let options=suggestions.filter { known.insert($0).inserted }
        guard options.contains("发布"), options.contains("暂存离开") else { throw DeskError("操作列表不完整。") }
        try job.save("verified")
        let decision = try brain.choose(goal:"用户授权现在发布这篇小红书图文一次。已经核实素材、标题、正文和账号，公开且未定时。选择执行发布的下一步。",options:options)
        guard decision == "发布" else { throw DeskError("本机模型没有选择发布。") }
        try job.verify()
        guard let latest = try chrome.page([CreatorPage.composer]) else { throw DeskError("发布页已变更。") }
        let button = try latest.review(job)
        try chrome.guardFocus()
        try Data(job.folder.lastPathComponent.utf8).write(to:job.marker,options:.withoutOverwriting)
        try job.save("submitting")
        try chrome.click(button.el)
        try verifyReceipt()
    }
    func verifyReceipt() throws {
        let until = ProcessInfo.processInfo.systemUptime + 25
        var success = false
        while ProcessInfo.processInfo.systemUptime < until {
            if let page = try chrome.page([CreatorPage.success,CreatorPage.composer]) {
                if page.location.path == CreatorPage.success && page.contains("发布成功") ||
                    page.location.path == CreatorPage.composer && page.location.query?.contains("published=true")==true && page.heading==nil {
                    success = true
                    try job.save("accepted")
                    break
                }
                if page.contains("发布失败") { throw DeskError("平台提示发布失败，未重试。") }
            }
            pause(0.32)
        }
        guard success else { throw DeskError("未取得成功回执。请在笔记管理核实，禁止重新发布。") }
        pause(5.4)
        try chrome.route(CreatorPage.manager)
        let page=try chrome.read(CreatorPage.manager,account:job.account,timeout:24) { $0.contains(job.draft.title) }
        let matches=page.labels.filter { $0.contains(job.draft.title) }
        guard matches.count==1 else { throw DeskError("列表中无法唯一核对笔记。") }
        try job.save(matches[0].contains("审核中") ? "in_review" : "listed")
    }
}

@main struct ApxelPublisher {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        do {
            let args=CommandLine.arguments
            guard args.count == 4 && args[1]=="--publish", !args[3].isEmpty else { throw DeskError("从 Apxel 发布任务启动，并指定本次材料和账号。") }
            let folder=URL(fileURLWithPath:args[2],isDirectory:true).standardizedFileURL
            let jobs=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Apxel Publisher/Jobs",isDirectory:true)
            guard folder.deletingLastPathComponent().path == jobs.path, folder.resolvingSymlinksInPath().path == folder.path,
                  folder.lastPathComponent.hasPrefix("job.") else { throw DeskError("非本机任务。") }
            let lock = open(jobs.appendingPathComponent("active.lock").path,O_RDWR|O_CREAT,0o600)
            guard lock>=0 && flock(lock,LOCK_EX|LOCK_NB)==0 else { throw DeskError("已有发布任务正在进行。") }
            defer { close(lock) }
            let job=PublishJob(folder:folder,draft:try JSONDecoder().decode(Draft.self,from:Data(contentsOf:folder.appendingPathComponent("draft.json"))),fingerprint:try String(contentsOf:folder.appendingPathComponent("draft.sha256"),encoding:.utf8),account:args[3])
            try job.verify()
            guard !FileManager.default.fileExists(atPath:job.marker.path) else { throw DeskError("本素材曾尝试提交，禁止重复发布。") }
            if !AXIsProcessTrusted() {
                try job.save("awaiting_accessibility")
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
                _ = try waitUntil(600,"需要给 Apxel Publisher 开启辅助功能。尚未提交。") { AXIsProcessTrusted() ? true:nil }
                logStep("ACCESS granted, waiting for System Settings before opening Chrome")
                pause(5)
            }
            try job.save("starting_browser")
            let brain=PublisherBrain()
            defer { brain.close() }
            let publisher=Publication(job:job,chrome:try CreatorChrome(),brain:brain)
            try publisher.run()
            logStep("APXEL FINISHED")
        } catch {
            logStep("APXEL STOP: "+error.localizedDescription)
            exit(1)
        }
    }
}
