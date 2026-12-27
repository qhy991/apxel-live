import AppKit

struct ApxelPrepare {
    @MainActor static func run(_ args: [String]) {
        do {
            let classify = args.count == 3 && args[2] == "--classify"
            let retitle = args.count == 4 && args[2] == "--propose-title"
            guard args.count == 2 || classify || retitle else {
                throw DeskError("Usage: ApxelDesk --prepare-publish job account [--classify | --propose-title input.json]")
            }
            let folder = URL(fileURLWithPath:args[0], isDirectory:true).standardizedFileURL
            let account = args[1]
            let lock = open(folder.deletingLastPathComponent().appendingPathComponent("active.lock").path,
                            O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard lock >= 0 else { throw DeskError("无法锁定发布任务。") }
            defer { close(lock) }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw DeskError("已有发布任务正在进行。") }
            let brain = PublisherBrain()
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
