import AppKit

@main struct ApxelPrepare {
    @MainActor static func main() {
        do {
            let args = CommandLine.arguments
            guard args.count == 3 else { throw DeskError("Usage: ApxelPrepare job account") }
            let folder = URL(fileURLWithPath:args[1], isDirectory:true).standardizedFileURL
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
            try pin.write(to:folder.appendingPathComponent("draft.sha256"),atomically:true,encoding:.utf8)
            try job.save("prepared")
        } catch {
            FileHandle.standardError.write(Data(("PREPARE STOP: "+error.localizedDescription+"\n").utf8))
            exit(1)
        }
    }
}
