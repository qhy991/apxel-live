import AppKit

struct ApxelPrepare {
    private static func adopt(_ args: [String], into folder: URL, account: String) throws {
        let stage = URL(fileURLWithPath: args[3], isDirectory: true).standardizedFileURL
        let title = args[4], pin = args[5], infra = args[6]
        let preview = URL(fileURLWithPath: args[7], isDirectory: true).standardizedFileURL
        let files = FileManager.default
        let changed = DeskError("标题、图文或群聊与确认的预览不符，请重新预览。")
        guard TitleSource.wellFormed(title), infra == "0" || infra == "1",
              stage.lastPathComponent.hasPrefix(".review-"),
              stage.deletingLastPathComponent().path == folder.deletingLastPathComponent().path,
              stage.resolvingSymlinksInPath().path == stage.path,
              folder.resolvingSymlinksInPath().path == folder.path else { throw changed }
        let approved = try PublishJob.load(preview, account: "Preview")
        guard approved.draft.title == title, approved.fingerprint == pin,
              let decision = try InfraDecision.load(for: approved), decision.infra == (infra == "1") else { throw changed }
        let manifest = stage.appendingPathComponent("input.json")
        let input = try JSONDecoder().decode(Draft.self, from: Data(contentsOf: manifest))
        var draft = input
        draft.title = title
        let job = PublishJob(folder: stage, draft: draft, fingerprint: pin, account: account)
        try job.verify()
        guard draft.sourceDigest == approved.draft.sourceDigest,
              folder.lastPathComponent == "job." + draft.sourceDigest,
              !files.fileExists(atPath: job.marker.path) else { throw changed }
        if files.fileExists(atPath: folder.path) {
            let existing = try PublishJob.load(folder, account: account)
            guard existing.fingerprint == pin, try InfraDecision.load(for: existing)?.infra == decision.infra else {
                throw DeskError("已有任务与确认的预览不符，已停止。")
            }
            return
        }

        // The pin covers ordered image bytes. Both manifests store absolute paths after the atomic move.
        let images = draft.images.map { folder.appendingPathComponent("images").appendingPathComponent(URL(fileURLWithPath: $0).lastPathComponent).path }
        func relocated(_ value: Draft) throws -> Data {
            try JSONEncoder().encode(Draft(title: value.title, images: images, archive: value.archive,
                                           sourceDigest: value.sourceDigest, body: value.body))
        }
        try relocated(input).write(to: manifest, options: .atomic)
        try relocated(draft).write(to: stage.appendingPathComponent("draft.json"), options: .withoutOverwriting)
        try pin.write(to: stage.appendingPathComponent("draft.sha256"), atomically: true, encoding: .utf8)
        try JSONEncoder().encode(decision).write(to: stage.appendingPathComponent("infra.json"), options: .withoutOverwriting)
        try job.save("prepared")
        try files.moveItem(at: stage, to: folder)
    }

    @MainActor static func run(_ args: [String]) {
        do {
            let conversation = args.count == 4 && args[2] == "--conversation" && args[1] == "Preview"
                ? MiniCPMProfile(rawValue:args[3]) : nil
            let classify = conversation != nil || (args.count == 3 && args[2] == "--classify")
            let retitle = args.count == 4 && args[2] == "--propose-title"
            let reviewed = args.count == 8 && args[2] == "--reviewed"
            guard args.count == 2 || classify || retitle || reviewed else {
                throw DeskError("Usage: ApxelDesk --prepare-publish job account [--classify | --propose-title input.json | --reviewed stage title pin infra preview]")
            }
            let folder = URL(fileURLWithPath:args[0], isDirectory:true).standardizedFileURL
            let account = args[1]
            let lock = open(folder.deletingLastPathComponent().appendingPathComponent("active.lock").path,
                            O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard lock >= 0 else { throw DeskError("无法锁定发布任务。") }
            defer { close(lock) }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw DeskError("已有发布任务正在进行。") }
            if reviewed {
                try adopt(args, into: folder, account: account)
                return
            }
            let brain = PublisherBrain(conversation:conversation)
            defer { brain.close() }
            if retitle {
                let job = try PublishJob.load(folder,account:account)
                let source = try JSONDecoder().decode(Draft.self, from:Data(contentsOf:URL(fileURLWithPath:args[3])))
                try TitleRevision.propose(for:job,source:source,brain:brain)
                return
            }
            var draft = try JSONDecoder().decode(Draft.self,from: Data(contentsOf:folder.appendingPathComponent("input.json")))
            _ = try draft.validate(folder)
            let result = folder.appendingPathComponent("draft.json")
            if FileManager.default.fileExists(atPath:result.path) {
                let before = try JSONDecoder().decode(Draft.self,from:Data(contentsOf:result))
                guard before.sourceDigest == draft.sourceDigest && before.images == draft.images && before.body == draft.body else {
                    throw DeskError("已有任务与当前素材不一致。")
                }
                draft.title = before.title
            } else {
                draft.title = try brain.title(explicit:draft.title, body:draft.body, cover:draft.images[0])
                try JSONEncoder().encode(draft).write(to:result,options:.withoutOverwriting)
            }
            let pin=try draft.validate(folder)
            let job=PublishJob(folder:folder,draft:draft,fingerprint:pin,account:account)
            try job.verify()
            guard !FileManager.default.fileExists(atPath:job.marker.path) else { throw DeskError("本份素材已尝试提交，禁止重复发布。") }
            let pinFile = folder.appendingPathComponent("draft.sha256")
            if FileManager.default.fileExists(atPath: pinFile.path) {
                guard try String(contentsOf: pinFile, encoding: .utf8) == pin else {
                    throw DeskError("任务内容发生变化，停止发布。")
                }
            } else {
                try pin.write(to: pinFile, atomically: true, encoding: .utf8)
            }
            if classify {
                let decision = try brain.classify(job)
                logStep("CLASSIFIED infra=\(decision.infra)")
            }
            if !FileManager.default.fileExists(atPath: job.receipt.path) {
                try job.save("prepared")
            }
        } catch {
            let prefix = error is DeskError ? "PREPARE STOP: " : "PREPARE ERROR: "
            let detail = error.localizedDescription.components(separatedBy: .newlines).joined(separator: " ")
            FileHandle.standardError.write(Data((prefix + detail + "\n").utf8))
            exit(1)
        }
    }
}
