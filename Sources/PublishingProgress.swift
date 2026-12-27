import Foundation

struct PublishingProgress {
    private struct Receipt: Decodable {
        let sourceDigest, state: String
    }

    private let source: String?
    private let job: URL
    private let started = Date()
    private let clock = ContinuousClock.now

    init(source: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.source = source
        job = home.appendingPathComponent("Library/Application Support/Apxel Publisher/Jobs/job." + source)
    }

    init(preview: URL) {
        source = nil
        job = preview
    }

    @MainActor func track(_ show: @escaping @MainActor (String) -> Void) -> Task<Void, Error> {
        Task {
            while !Task.isCancelled {
                let text = await label()
                try Task.checkCancellation()
                show(text)
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    func label() async -> String {
        "\(stage()) \(clock.duration(to: .now).components.seconds)秒"
    }

    private func stage() -> String {
        guard job.resolvingSymlinksInPath().path == job.path else { return "核对任务" }
        let files = FileManager.default
        if !files.fileExists(atPath: job.appendingPathComponent("input.json").path) { return "检查素材" }
        if !files.fileExists(atPath: job.appendingPathComponent("draft.json").path) { return "本机拟题" }
        if !files.fileExists(atPath: job.appendingPathComponent("infra.json").path) { return "本机分类" }

        guard let source else { return "核对预览" }
        let url = job.appendingPathComponent("receipt.json")
        guard let info = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
              info.isRegularFile == true, let written = info.contentModificationDate, written >= started,
              let data = try? Data(contentsOf: url),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.sourceDigest == source else { return "核对任务" }
        switch receipt.state {
        case "prepared", "starting_browser": return "核对账号"
        case "choosing_images": return "选择图片"
        case "uploading": return "上传图文"
        case "configuring": return "设置选项"
        case "checking_preview", "verified": return "核对预览"
        case "submitting", "listed": return "核对回执"
        default: return "核对任务"
        }
    }
}
