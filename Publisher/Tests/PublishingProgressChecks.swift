import Foundation

@main struct PublishingProgressChecks {
    static func main() async throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? files.removeItem(at: home) }
        let source = String(repeating: "a", count: 64)
        let job = home.appendingPathComponent("Library/Application Support/Apxel Publisher/Jobs/job." + source)
        try files.createDirectory(at: job, withIntermediateDirectories: true)
        let receipt = job.appendingPathComponent("receipt.json")
        func save(_ state: String, digest: String) throws {
            let fields = ["sourceDigest": digest, "state": state, "account": "private", "title": "private"]
            try JSONEncoder().encode(fields).write(to: receipt, options: .atomic)
        }
        try save("submitting", digest: source)
        try files.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: receipt.path)
        let progress = PublishingProgress(source: source, home: home)
        func expect(_ stage: String) async {
            let text = await progress.label()
            precondition(text.hasPrefix(stage + " ") && text.hasSuffix("秒") &&
                         Int(text.dropFirst(stage.count + 1).dropLast()) != nil, text)
        }
        await expect("检查素材")
        try Data().write(to: job.appendingPathComponent("input.json"))
        await expect("本机拟题")
        try Data().write(to: job.appendingPathComponent("draft.json"))
        await expect("本机分类")
        try Data().write(to: job.appendingPathComponent("infra.json"))
        await expect("核对任务")
        try save("uploading", digest: "other")
        await expect("核对任务")
        try save("uploading", digest: source)
        await expect("上传图文")
        let local = await PublishingProgress(preview: job).label()
        precondition(local.hasPrefix("核对预览 "), local)
        try save("listed", digest: source)
        await expect("核对回执")
        try Data().write(to: receipt)
        await expect("核对任务")
        print("PASS publishing progress, cached files, stale and mismatched receipts, no premature success")
    }
}
