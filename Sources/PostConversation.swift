import AppKit
import Combine

// A revision owns its private workspace until the reader or the handoff finishes.
final class PostPreview {
    let preview: LinkPreview
    let infra: Bool
    private let workspace: URL

    init(archive: URL, title: String?, profile: MiniCPMProfile, lifetime: Pipe,
         inspected: @escaping (Draft) -> Void) throws {
        let files = FileManager.default
        let parent = try files.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("Apxel-Post-" + UUID().uuidString, isDirectory:true)
        try files.createDirectory(at:parent,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        do {
            let folder = parent.appendingPathComponent("preview",isDirectory:true)
            let result = try LinkPost.prepare(folder,archive,reviewTitle:title,
                                              conversation:(profile,lifetime),inspected:inspected)
            let job = PublishJob(folder:folder,draft:result.draft,fingerprint:result.pin,account:"Preview")
            guard let decision = try InfraDecision.load(for:job) else { throw DeskError("无法核对群聊设置。") }
            workspace = parent
            preview = result
            infra = decision.infra
        } catch {
            try? files.removeItem(at:parent)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at:workspace) }
}

@MainActor
final class PostConversation: ObservableObject {
    enum Phase: Equatable {
        case preparing, paused, review(String), submitting, ended
    }
    private struct Authorization {
        let day, token, source: String
        init(_ check: String) throws {
            guard let m = check.wholeMatch(of: #/([0-9]{4}-[0-9]{2}-[0-9]{2}) ([0-9a-f]{64}) ([0-9a-f]{64})/#)
            else { throw DeskError("无法核实账号、日期和原 ZIP。") }
            day = String(m.1)
            token = String(m.2)
            source = String(m.3)
        }
    }

    @Published private(set) var phase: Phase = .preparing
    @Published private(set) var archive: URL?
    @Published private(set) var preview: PostPreview?
    @Published private(set) var message = "正在查找图文包…"
    @Published private(set) var partial = ""
    @Published private(set) var listening = false
    @Published private(set) var audioNotice = ""
    @Published private(set) var spoken: Bool
    @Published var input = ""
    var onClose: (() -> Void)?
    let rehearsal: Bool
    private let speech = LocalSpeech()
    private let model = Inference()
    private var authorization: Authorization?
    private var work: Task<Void,Never>?
    private var expiry: Task<Void,Never>?
    private var edits = [PostCommand]()
    private var usedCodes = Set<String>()
    private var recognizing = false
    private var lifetime: Pipe?

    var editable: Bool { phase != .submitting && phase != .ended }
    var readyCode: String? {
        guard case .review(let code) = phase, partial.isEmpty, input.isEmpty else { return nil }
        return code
    }

    init(rehearsal archive: URL?, spoken: Bool) {
        self.archive = archive
        rehearsal = archive != nil || !PublishingMenu.canPublish
        self.spoken = spoken
        speech.shouldInterrupt = { PostCommand.parse($0).interrupts }
        speech.onTurnStart = { [weak self] in self?.partial = "" }
        speech.onListening = { [weak self] active in self?.listening = active }
        speech.onFailure = { [weak self] error in
            self?.partial = ""
            self?.audioNotice = error
        }
        speech.onTranscript = { [weak self] text, final in self?.receive(text,final:final) }
    }

    func begin(wav: Data?) {
        if spoken { speech.listen() }
        armTimeout()
        work = Task { [self] in
            do {
                if archive == nil {
                    let latest = try await Task.detached { try PublishingMenu.latestArchive(in:.downloadsDirectory) }.value
                    guard let latest else { throw DeskError("下载目录中找不到唯一最新的 *_cards.zip。") }
                    archive = latest
                }
                guard editable, let archive else { return }
                if !rehearsal {
                    authorization = try await Authorization(PublishingMenu.inbox(["--check-now",archive.path]))
                }
                guard editable else { return }
                work = nil
                if let wav {
                    let image = try ActionCard.jpeg(labels:["仅预览最新一篇","自动排期最新一篇","立即发布最新一篇到小红书","取消发布"],
                                                    app:"Apxel Live",voice:true)
                    recognizing = true
                    if phase != .paused { report(model.profile.name + " 正在核对语音…", voice:"听到了，正在核对你的要求。") }
                    model.voice(wav,image:image) { [weak self] update in self?.selection(update) }
                } else { advance() }
            } catch { end(error.localizedDescription) }
        }
    }

    private func selection(_ update: Inference.Update) {
        guard editable, recognizing else { return }
        if case .partial = update { return }
        recognizing = false
        model.cancel()
        switch update {
        case .done("3"): advance()
        case .failed(let reason): end(reason)
        default: end("语音没有选中立即发布，已停止。")
        }
    }

    private func advance() {
        guard editable, phase != .paused, work == nil, !recognizing, let archive else { return }
        do {
            var title = preview?.preview.draft.title
            if let current = title {
                let pending = edits
                edits.removeAll()
                let changed = try pending.reduce(current) { try $1.title(from:$0) }
                if changed == current { present(); return }
                title = changed
            }
            phase = .preparing
            if let title {
                report("新标题「\(title)」正在核对分类…",voice:"标题改成了，\(title)。正在核对群聊。")
            } else {
                message = "正在检查图文包…"
            }
            let nextTitle = title, pipe = Pipe(), profile = model.profile
            lifetime = pipe
            work = Task { [self] in
                do {
                    let draft = try await Task.detached(priority:.userInitiated) { [weak self] in
                        try PostPreview(archive:archive,title:nextTitle,profile:profile,lifetime:pipe) { [weak self] source in
                            guard nextTitle == nil else { return }
                            Task { @MainActor [weak self] in
                                guard let self, self.lifetime === pipe, self.phase == .preparing, self.edits.isEmpty else { return }
                                self.report("已找到 \(source.images.count) 张图，正在本机拟题和分类。")
                            }
                        }
                    }.value
                    lifetime = nil
                    guard editable, !Task.isCancelled else { return }
                    if let source = authorization?.source ?? preview?.preview.draft.sourceDigest,
                       source != draft.preview.draft.sourceDigest { throw DeskError("ZIP 内容变了，本次未提交。") }
                    work = nil
                    preview = draft
                    advance()
                } catch { end(error.localizedDescription) }
            }
        } catch {
            phase = .paused
            report(error.localizedDescription)
        }
    }

    private func present() {
        guard let review = preview else { return }
        let draft = review.preview.draft
        guard let code = (1...9).flatMap({ i in (1...9).map { "\(i)\($0)" } }).filter({ !usedCodes.contains($0) }).randomElement()
        else { end("这次修改次数过多，请重新开始。"); return }
        usedCodes.insert(code)
        phase = .review(code)
        let group = review.infra ? "将关联 \(Appointment.group) 群聊。" : "不添加群聊。"
        report("\(draft.images.count) 张图，\(group)",voice:"\(draft.images.count) 张图，标题是，\(draft.title)。\(group)请核对这一版。")
        armTimeout()
    }

    func receive(_ text: String, final: Bool) {
        guard editable else { return }
        let command = PostCommand.parse(text)
        partial = final ? "" : text
        if command.interrupts { speech.silence() }
        guard final, !text.isEmpty else { return }
        if command != .unknown { armTimeout() }
        switch command {
        case .cancel: end("已取消，没有提交。")
        case .pause:
            phase = .paused
            report("已暂停。可以修改标题或说「继续」。", voice:"好，先不发。")
        case .resume:
            guard phase == .paused else { return }
            phase = .preparing
            message = "正在准备图文…"
            advance()
        case .status:
            if phase == .paused { report("已暂停，尚未提交。") }
            else if let title = preview?.preview.draft.title, case .review = phase {
                report(message,voice:"\(title)。\(message)")
            } else { report(message) }
        case .replace, .include:
            if case .replace = command { edits.removeAll() }
            edits.append(command)
            phase = .preparing
            if work != nil || recognizing { report("已记下改动，准备好后会按新要求处理。") }
            advance()
        case .approve(let code):
            if readyCode == code && !speech.speaking { confirm(code) }
            else { message = "请等播报结束，核对当前版本再确认。" }
        case .unknown:
            if !listening { message = "可以说「标题改成…」「暂停」或「取消」。" }
        }
    }

    func sendInput() {
        guard partial.isEmpty else { return }
        let text = input
        input = ""
        receive(text,final:true)
    }

    func confirm(_ code: String) {
        guard code == readyCode, let review = preview else { return }
        if rehearsal { end("演练完成。没有打开 Chrome，也没有提交。"); return }
        guard let authorization, PublishingMenu.canPublish else { end("无法确认发布账号，未提交。"); return }
        phase = .submitting
        expiry?.cancel()
        speech.stop()
        report("正在交给 Chrome。请保持前台，已停止听取改令。",voice:"已确认。请保持浏览器在前台。")
        work = Task { [self] in
            let p = review.preview
            do {
                try await Task.detached { try p.verify() }.value
                let updates = PublishingProgress(source:authorization.source).track { [weak self] label in
                    self?.showProgress(label,infra:review.infra)
                }
                defer { updates.cancel() }
                let result = try await PublishingMenu.inbox(["--publish-reviewed",p.archive.path,
                    authorization.day,authorization.token,p.draft.title,p.pin,review.infra ? "1" : "0",p.folder.path])
                guard let last = result.split(whereSeparator:\.isNewline).last else { throw DeskError("请核对笔记管理。") }
                end(String(last))
            } catch { end(error.localizedDescription) }
        }
    }

    private func showProgress(_ label: String, infra: Bool) {
        guard phase == .submitting else { return }
        let stage = String(label.prefix(while:{ !$0.isWhitespace }))
        if !message.hasPrefix(stage) && ["上传图文","设置选项","核对回执"].contains(stage) {
            report(label,voice:stage == "设置选项" && infra ? "正在关联 \(Appointment.group) 群聊。" : "正在" + stage)
        } else { message = label }
    }

    private func report(_ text: String, voice: String? = nil) {
        message = text
        if spoken && partial.isEmpty { speech.say(voice ?? text) }
    }

    func toggleAudio() {
        guard editable else { return }
        spoken.toggle()
        partial = ""
        audioNotice = ""
        if spoken { speech.listen(); armTimeout() }
        else { speech.stop() }
    }

    func suspendForHide() {
        if editable { phase = .paused; message = "已暂停。点击继续后再核对。" }
        spoken = false
        speech.stop()
        partial = ""
    }

    private func armTimeout() {
        expiry?.cancel()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(300)) } catch { return }
            guard let self, editable else { return }
            if spoken { toggleAudio() }
            if case .review = phase {
                phase = .paused
                message = "确认已过期，已关闭监听。点击继续可重新核对。"
            }
        }
    }

    private func end(_ result: String) {
        guard phase != .ended else { return }
        phase = .ended
        shutdown()
        report(result)
    }

    func shutdown() {
        expiry?.cancel()
        try? lifetime?.fileHandleForWriting.close()
        lifetime = nil
        if phase != .submitting { work?.cancel() }
        work = nil
        model.cancel()
        speech.stop()
        partial = ""
    }

    func close() {
        guard phase != .submitting else { return }
        phase = .ended
        shutdown()
        preview = nil
        onClose?()
        onClose = nil
    }
}
