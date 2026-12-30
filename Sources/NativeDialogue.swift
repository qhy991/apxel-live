import Foundation
import Combine

// Keep spoken frames in order. During slow inference one pending quiet second is
// enough to advance the model clock, without delaying a new utterance behind silence.
struct DuplexInput {
    private var pending: [Data] = []
    private var quietTail = false
    var count: Int { pending.count }

    static func level(_ pcm: Data) -> Double {
        pcm.withUnsafeBytes { raw in
            var power = 0.0
            for i in stride(from:0,to:raw.count,by:2) {
                let value = Double(Int16(littleEndian:raw.loadUnaligned(fromByteOffset:i,as:Int16.self)))
                power += value*value
            }
            return sqrt(power / 16000) / 32768
        }
    }

    mutating func append(_ pcm: Data, quiet: Bool) throws {
        if quiet && quietTail { return }
        guard pending.count < 8 else { throw DeskError("模型处理速度跟不上录音，已关闭麦克风。请改用短句或连续对话。") }
        pending.append(pcm)
        quietTail = quiet
    }

    mutating func next() -> Data? {
        guard !pending.isEmpty else { return nil }
        if pending.count == 1 { quietTail = false }
        return pending.removeFirst()
    }
}

@MainActor final class NativeDialogue: ObservableObject {
    enum Phase: Equatable { case loading, listening, speaking, cutting, ended(String) }
    @Published private(set) var phase = Phase.loading
    @Published private(set) var answer = ""
    @Published private(set) var latency: Int?
    @Published private(set) var buffered = 0
    @Published private(set) var level = 0.0
    @Published private(set) var complete = false
    private let audio = NativeSound()
    private let worker = DuplexWorker()
    private var pending = DuplexInput()
    private var task: Task<Void,Never>?
    private var limit: Task<Void,Never>?
    private var pressure: DispatchSourceMemoryPressure?
    var active: Bool {
        switch phase {
        case .listening, .speaking, .cutting: return true
        default: return false
        }
    }

    var draft: String? {
        let text = answer.trimmingCharacters(in:.whitespacesAndNewlines)
        guard active, complete, !text.isEmpty, text.count <= 240, !text.contains(where: \.isNewline),
              !Intent.requestsLatestPost(text) else { return nil }
        return text
    }

    func start() {
        guard phase == .loading, task == nil else { return }
        let watch = DispatchSource.makeMemoryPressureSource(eventMask:.critical,queue:.main)
        watch.setEventHandler { [weak self] in self?.stop("系统内存不足，已释放模型。") }
        pressure = watch
        watch.resume()
        task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                try await worker.start()
                try Task.checkCancellation()
                audio.onFrame = { [weak self] data in self?.receive(data) }
                audio.onVoiceStart = { [weak self] in self?.interrupt() }
                audio.onFailure = { [weak self] why in self?.stop(why) }
                try await audio.start()
                try Task.checkCancellation()
                phase = .listening
                task = nil
                limit = Task { [weak self] in
                    do { try await Task.sleep(for:.seconds(300)) } catch { return }
                    self?.stop("本轮已满五分钟，麦克风已关闭。")
                }
            } catch { if !Task.isCancelled { stop(error.localizedDescription) } }
        }
    }

    private func receive(_ pcm: Data) {
        guard active, pcm.count == 32000 else { return }
        level = DuplexInput.level(pcm)
        do {
            try pending.append(pcm,quiet:level < 0.001)
            buffered = pending.count
            pump()
        } catch { stop(error.localizedDescription) }
    }

    func interrupt() {
        guard phase == .speaking else { return }
        audio.interrupt()
        phase = .cutting
        answer = ""
        complete = false
        pump()
    }

    private func pump() {
        guard active, task == nil else { return }
        task = Task { [weak self] in
            guard let self else { return }
            do {
                while active && !Task.isCancelled {
                    if phase == .cutting {
                        try await worker.cut()
                        try Task.checkCancellation()
                        phase = .listening
                        continue
                    }
                    guard let pcm = pending.next() else { break }
                    buffered = pending.count
                    let result = try await worker.send(pcm)
                    try Task.checkCancellation()
                    guard phase != .cutting else { continue }
                    let h = result.header
                    latency = h.ms
                    if h.event == "speak" {
                        if phase != .speaking || complete { answer = "" }
                        answer += h.text ?? ""
                        phase = .speaking
                        complete = h.final == true
                    } else {
                        if phase == .speaking { complete = true }
                        phase = .listening
                    }
                    try audio.play(result.pcm)
                }
                task = nil
            } catch { if !Task.isCancelled { stop(error.localizedDescription) } }
        }
    }

    func stop(_ reason: String = "本轮已结束。") {
        if case .ended = phase { return }
        phase = .ended(reason)
        task?.cancel()
        task = nil
        limit?.cancel()
        pressure?.cancel()
        pressure = nil
        audio.stop()
        worker.stop()
        answer = ""
        complete = false
        pending = DuplexInput()
        buffered = 0
        level = 0
    }
}
