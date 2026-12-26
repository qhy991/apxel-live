import AppKit

@main struct ApxelPrepare {
    @MainActor static func main() {
        do {
            let args = CommandLine.arguments
            let classify = args.count == 4 && args[3] == "--classify"
            guard args.count == 3 || classify else { throw DeskError("Usage: ApxelPrepare job account [--classify]") }
            let folder = URL(fileURLWithPath:args[1], isDirectory:true).standardizedFileURL
            let lock = open(folder.deletingLastPathComponent().appendingPathComponent("active.lock").path,
                            O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard lock >= 0 else { throw DeskError("无法锁定发布任务。") }
            defer { close(lock) }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw DeskError("已有发布任务正在进行。") }
            var draft = try JSONDecoder().decode(Draft.self,from: Data(contentsOf:folder.appendingPathComponent("input.json")))
            _ = try draft.validate(folder)
            let brain = PublisherBrain()
            defer { brain.close() }
            let result = folder.appendingPathComponent("draft.json")
            if FileManager.default.fileExists(atPath:result.path) {
                let before = try JSONDecoder().decode(Draft.self,from:Data(contentsOf:result))
                guard before.sourceDigest == draft.sourceDigest && before.images == draft.images && before.body == draft.body else {
                    throw DeskError("已有任务与当前素材不一致。")
                }
                draft.title = before.title
            } else {
                draft.title = try brain.title(explicit:draft.title,body:draft.body,cover:draft.images[0])
                try JSONEncoder().encode(draft).write(to:result,options:.withoutOverwriting)
            }
            let pin=try draft.validate(folder)
            let job=PublishJob(folder:folder,draft:draft,fingerprint:pin,account:args[2])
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
            FileHandle.standardError.write(Data(("PREPARE STOP: "+error.localizedDescription+"\n").utf8))
            exit(1)
        }
    }
}
