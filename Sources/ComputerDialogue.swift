import AppKit
import Combine

enum SpokenTask: Equatable {
    case stopListening, pause, cancel, resume, status, approve, revise(String), request(String)

    init(_ input: String) {
        let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let text = input.trimmingCharacters(in:trim)
        let words = text.filter { !$0.isWhitespace }
        switch words {
        case "停止监听","结束对话","关闭麦克风","退出对话","结束连续对话": self = .stopListening
        case "取消","取消任务","不要了","别点了","停止任务": self = .cancel
        case "暂停","暂停一下","停下","停一下","等一下","等等","停止","停","stop": self = .pause
        case "继续","继续任务","恢复任务": self = .resume
        case "再说一遍","现在呢","进度","到哪了","怎么样了","刚才的结果是什么","说一下进度": self = .status
        case "确认执行","确认开始": self = input.contains(where:{ "？?".contains($0) }) ? .request(text) : .approve
        default:
            let revised = text.replacing(#/^(?:等一下|停一下|等等)[\s，,。]*/#,with:"")
            if let next = Voice.changedGoal(revised) { self = .revise(next) }
            else { self = .request(text) }
        }
    }
    var interrupts: Bool {
        switch self {
        case .stopListening,.pause,.cancel,.revise: return true
        default: return false
        }
    }
}

// One recognition request belongs to one preview and one foreground application.
@MainActor final class ComputerDialogue: ObservableObject {
    struct Turn: Equatable {
        let pid: pid_t?
        let phase: Phase
        let review: UUID
    }
    @Published private(set) var listening = false
    @Published private(set) var partial = ""
    private let audio = LocalSpeech()
    private var timeout: Task<Void,Never>?
    private weak var desk: Desk?
    private var origin: Turn?
    private var interrupted = false
    private var lastSpoken = ""
    private var progressStep: String?

    init(_ desk: Desk) {
        self.desk = desk
        audio.onTurnStart = { [weak self] in self?.beginTurn() }
        audio.onListening = { [weak self] active in self?.listening = active }
        audio.shouldInterrupt = { SpokenTask($0).interrupts }
        audio.onTranscript = { [weak self] text,final in self?.receive(text,final:final) }
        audio.onFailure = { [weak self] message in self?.desk?.endDialogue(message) }
    }

    func start() {
        renew()
        audio.listen()
    }

    func stop() {
        desk = nil
        timeout?.cancel()
        timeout = nil
        audio.stop()
        origin = nil
    }

    private func renew() {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(300)) } catch { return }
            self?.desk?.endDialogue("五分钟没有新指令，已关闭连续对话。")
        }
    }

    func beginTurn() {
        origin = desk?.dialogueTurn
        interrupted = false
        partial = ""
    }

    func progress(_ step: String) {
        guard progressStep != step, partial.isEmpty else { return }
        progressStep = step
        say("我正在看当前窗口，请稍等。")
    }

    func transition(_ words: String = "") {
        progressStep = nil
        if words.isEmpty { audio.silence() }
        audio.restartTurn()
        say(words)
    }

    func say(_ words: String) {
        guard !words.isEmpty else { return }
        lastSpoken = String(words.prefix(160))
        if listening { audio.say(lastSpoken) }
    }

    func receive(_ text: String, final: Bool) {
        guard let desk, desk.dialogue === self, let origin, !text.isEmpty else { return }
        let command = SpokenTask(text)
        partial = final ? "" : text
        if command.interrupts && !interrupted {
            interrupted = true
            audio.silence()
            desk.pauseForSpeech()
        }
        guard final else { return }
        self.origin = nil
        renew()
        if interrupted && !command.interrupts {
            say("已暂停，请重新说出目标。")
            return
        }
        switch command {
        case .stopListening: desk.endDialogue("已关闭连续对话。")
        case .pause: say(desk.canResumeComputer ? "已暂停。" : "已停止。")
        case .cancel: desk.cancelSpokenTask(); say("已取消后续操作。")
        case .status:
            if desk.phase == .executing { say("还在执行。"+desk.title) }
            else { say(lastSpoken.isEmpty ? "我在听，请说出目标。" : lastSpoken) }
        default:
            let now = desk.dialogueTurn
            guard origin.pid == now.pid, origin.pid != nil, desk.prompt.isEmpty else {
                say("窗口或输入内容已变化，请重新核对。")
                return
            }
            if case .revise(let next) = command {
                guard !next.isEmpty else { say("请说出完整的新目标。"); return }
                desk.replaceSpokenTask(next)
                return
            }
            guard origin == now, !audio.speaking else { return }
            switch command {
            case .resume:
                if desk.canResumeComputer { desk.resumeComputer() }
                else { say("没有可继续的任务。") }
            case .approve:
                guard desk.canConfirmByVoice else { say("这一步需要你在面板上核对。"); return }
                desk.confirm(review:origin.review)
            case .request(let goal):
                guard !goal.isEmpty, [.idle,.failed,.question].contains(now.phase) else { return }
                desk.submitSpokenTask(goal)
            default: break
            }
        }
    }
}
