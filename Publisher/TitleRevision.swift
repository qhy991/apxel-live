import Foundation

struct TitleRevision: Codable {
    enum Stage: String, Codable { case proposed, saving, listed }
    let account, sourceDigest, fingerprint, oldTitle, newTitle, scheduledFor: String
    let infra: Bool
    var stage: Stage

    private struct Original: Decodable {
        let account, sourceDigest, title, scheduledFor, state: String
        let infra: Bool
        let requestedGroup: String?
    }

    private static func file(_ job: PublishJob) -> URL {
        job.folder.appendingPathComponent("title-revision.json")
    }
    private static func original(_ job: PublishJob) throws -> Original {
        try job.verify()
        let receipt = try JSONDecoder().decode(Original.self, from:Data(contentsOf:job.receipt))
        guard try String(contentsOf:job.marker,encoding:.utf8) == job.folder.lastPathComponent,
              ["listed","scheduled"].contains(receipt.state), receipt.account == job.account,
              receipt.sourceDigest == job.draft.sourceDigest, receipt.title == job.draft.title,
              receipt.requestedGroup == (receipt.infra ? Appointment.group : nil)
        else { throw DeskError("原笔记与排期回执不一致，停止改题。") }
        return receipt
    }

    @MainActor static func propose(for job: PublishJob, source: Draft, brain: PublisherBrain) throws {
        let original = try original(job)
        guard source.sourceDigest == original.sourceDigest, source.body == job.draft.body,
              source.archive == job.draft.archive, source.images.count == job.draft.images.count,
              !FileManager.default.fileExists(atPath:file(job).path)
        else { throw DeskError("素材不匹配或已有改题记录。") }
        logStep("ORIGINAL titleUTF16=\(source.title.utf16.count) body=\(source.body.count)")
        let title = try brain.title(explicit:source.title, body:source.body, cover:job.draft.images[0],archive:source.archive)
        guard title != original.title else { throw DeskError("没有得到不同的标题。") }
        let proposal = TitleRevision(account:job.account,sourceDigest:original.sourceDigest,
            fingerprint:job.fingerprint,oldTitle:original.title,newTitle:title,
            scheduledFor:original.scheduledFor,infra:original.infra,stage:.proposed)
        try JSONEncoder().encode(proposal).write(to:file(job),options:.withoutOverwriting)
        logStep("TITLE proposed \(title)")
    }

    static func read(for job: PublishJob) throws -> TitleRevision {
        let original = try original(job)
        let change = try JSONDecoder().decode(Self.self, from:Data(contentsOf:file(job)))
        guard change.account == job.account, change.sourceDigest == original.sourceDigest,
              change.fingerprint == job.fingerprint, change.oldTitle == original.title,
              change.infra == original.infra, change.scheduledFor == original.scheduledFor,
              change.newTitle != change.oldTitle, (1...20).contains(change.newTitle.utf16.count),
              change.newTitle.rangeOfCharacter(from:.controlCharacters.union(.newlines)) == nil
        else { throw DeskError("改题记录与原始任务不一致。") }
        return change
    }
    mutating func advance(to next: Stage, for job: PublishJob) throws {
        let current = try Self.read(for:job)
        guard current.newTitle == newTitle, current.stage == stage,
              (stage == .proposed && next == .saving) || (stage == .saving && next == .listed)
        else { throw DeskError("改题状态已变化，禁止重复保存。") }
        stage = next
        try JSONEncoder().encode(self).write(to:Self.file(job),options:.atomic)
        logStep("TITLE \(stage.rawValue)")
    }
}
