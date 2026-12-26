import AppKit
import AVFoundation
import Speech
import Vision
import ScreenCaptureKit

// The tap writes on the audio thread. Finishing seals the buffer before resampling it.
private final class VoiceClip {
    static let duration: TimeInterval = 12
    private let lock = NSLock()
    private var input: AVAudioPCMBuffer?

    init(format: AVAudioFormat) throws {
        guard format.commonFormat == .pcmFormatFloat32,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * Self.duration)) else {
            throw DeskError("无法准备麦克风录音。")
        }
        input = buffer
    }

    func append(_ chunk: AVAudioPCMBuffer) {
        lock.withLock {
            guard let input, chunk.format == input.format,
                  let source = chunk.floatChannelData, let destination = input.floatChannelData else { return }
            let frames = min(chunk.frameLength, input.frameCapacity - input.frameLength)
            guard frames > 0 else { return }
            let channels = input.format.isInterleaved ? 1 : Int(input.format.channelCount)
            for c in 0..<channels {
                destination[c].advanced(by: Int(input.frameLength) * input.stride)
                    .update(from: source[c], count: Int(frames) * input.stride)
            }
            input.frameLength += frames
        }
    }

    func wav() throws -> Data {
        let recorded = lock.withLock { defer { input = nil }; return input }
        guard let recorded, recorded.frameLength > 0 else { throw DeskError("没有录到声音，请重试。") }
        let rate = 16_000
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate), channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: recorded.format, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(rate) * Self.duration)) else {
            throw DeskError("无法准备语音格式。")
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .endOfStream; return nil }
            supplied = true
            state.pointee = .haveData
            return recorded
        }
        guard status != .error, output.frameLength > 0, let pcm = output.int16ChannelData?[0] else {
            throw DeskError("语音转换失败，请重试。")
        }
        let bytes = Int(output.frameLength) * 2
        var data = Data("RIFF".utf8)
        func put<T: FixedWidthInteger>(_ number: T) {
            withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) }
        }
        put(UInt32(36 + bytes))
        data.append(contentsOf: "WAVEfmt ".utf8)
        put(UInt32(16))
        put(UInt16(1))
        put(UInt16(1))
        put(UInt32(rate))
        put(UInt32(rate * 2))
        put(UInt16(2))
        put(UInt16(16))
        data.append(contentsOf: "data".utf8)
        put(UInt32(bytes))
        data.append(UnsafeRawPointer(pcm).assumingMemoryBound(to: UInt8.self), count: bytes)
        return data
    }
}

@MainActor
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    enum Finish { case manual, release }
    private enum Mode {
        case dictation, omni, monitor(() -> Void, (() -> Void)?), revision
        var monitoring: Bool {
            if case .monitor = self { return true }
            return false
        }
    }
    private var mode: Mode?
    private var clip: VoiceClip?
    private var finishReason: Finish?
    private var hint = ""
    private var engine: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var session = 0
    private let reader = AVSpeechSynthesizer()
    private var reading: AVSpeechUtterance?
    private var timeout: Timer?
    var onReadEnd: (() -> Void)?
    var onCaptureStart: (() -> Void)?
    var level: ((Double) -> Void)?
    var transcript: ((String, Bool) -> Void)?
    var monitorChanged: ((Bool) -> Void)?
    var recording: ((Data, String, Finish) -> Void)?
    var failed: ((String) -> Void)?

    func listen() { start(.dictation) }
    func listenOmni() { start(.omni) }

    func monitorStop(_ stop: @escaping () -> Void, change: (() -> Void)? = nil) {
        guard mode == nil, reading == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              SFSpeechRecognizer.authorizationStatus() == .authorized else { return }
        start(.monitor(stop, change))
    }

    func endStopMonitor() {
        if case .monitor = mode { cancel() }
    }

    private func start(_ kind: Mode) {
        cancel()
        mode = kind
        let token = session
        Task { [self] in
            guard token == session else { return }
            let monitoring = kind.monitoring
            if !monitoring {
                let permitted = await AVCaptureDevice.requestAccess(for: .audio)
                guard session == token else { return }
                guard permitted else { fail("请在系统设置中允许麦克风访问。"); return }
                if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                    _ = await withCheckedContinuation { reply in
                        SFSpeechRecognizer.requestAuthorization { reply.resume(returning: $0) }
                    }
                }
            }
            guard session == token else { return }
            do {
                let engine = AVAudioEngine()
                let node = engine.inputNode
                let format = node.outputFormat(forBus: 0)
                guard format.channelCount > 0 && format.sampleRate > 0 else { throw DeskError("没有可用的麦克风。") }
                if case .omni = kind { clip = try VoiceClip(format: format) }
                try startRecognition(token)
                node.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self, request, clip] buffer, _ in
                    clip?.append(buffer)
                    request?.append(buffer)
                    guard !monitoring, let data = buffer.floatChannelData?.pointee else { return }
                    var peak: Float = 0
                    for i in stride(from: 0, to: Int(buffer.frameLength), by: 8) { peak = max(peak, abs(data[i])) }
                    let volume = min(1, Double(peak) * 4)
                    DispatchQueue.main.async {
                        if self?.session == token, self?.engine != nil { self?.level?(volume) }
                    }
                }
                self.engine = engine
                try engine.start()
                if monitoring { monitorChanged?(true); return }
                onCaptureStart?()
                timeout = Timer.scheduledTimer(withTimeInterval: clip == nil ? 40 : VoiceClip.duration, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { if self?.session == token { self?.finish() } }
                }
            } catch { fail(error.localizedDescription) }
        }
    }

    private func startRecognition(_ token: Int) throws {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            if clip != nil { return }
            throw DeskError("请允许语音识别并在系统设置中下载中文听写资源。")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            DispatchQueue.main.async {
                guard let self, self.session == token else { return }
                self.recognized(text, final: final, failed: error != nil)
            }
        }
    }

    static func isStop(_ text:String) -> Bool {
        let phrase = text.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
        return ["停止", "停一下", "停下", "取消", "别点了", "暂停", "stop"].contains(where:phrase.hasSuffix)
    }

    static func changedGoal(_ text: String) -> String? {
        let separators = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
        let phrase = text.trimmingCharacters(in:separators)
        guard let prefix = ["更改任务", "改成", "换成"].first(where: phrase.hasPrefix) else { return nil }
        return String(phrase.dropFirst(prefix.count)).trimmingCharacters(in:separators)
    }

    private func recognized(_ text: String?, final: Bool, failed: Bool) {
        switch mode {
        case let .monitor(stop, change):
            if Self.isStop(text ?? "") {
                cancel()
                stop()
            } else if let change, let text, Self.changedGoal(text) != nil {
                mode = .revision
                monitorChanged?(false)
                change()
                recognized(text, final:final, failed:failed)
            } else if failed { cancel() }
            else if final { start(.monitor(stop, change)) }
        case .revision:
            guard !failed, let text, let next = Self.changedGoal(text) else {
                fail("任务已暂停，请输入完整的新目标。")
                return
            }
            if final {
                guard !next.isEmpty else { fail("任务已暂停，未听到新目标。"); return }
                cancel()
            } else if finishReason == nil {
                timeout?.invalidate()
                let token = session
                timeout = Timer.scheduledTimer(withTimeInterval: 1.6, repeats:false) { [weak self] _ in
                    MainActor.assumeIsolated { if self?.session == token { self?.finish() } }
                }
            }
            transcript?(next, final)
        case .omni:
            if let text, !text.isEmpty {
                hint = text
                transcript?(text, false)
            }
            if final || failed {
                task = nil
                if engine == nil { deliverRecording() }
            }
        case .dictation:
            if let text {
                if final { cancel() }
                transcript?(text, final)
            } else if failed { fail("没听清楚，请再试一次或输入文字。") }
        case nil: break
        }
    }

    private func fail(_ message: String) {
        if case .monitor = mode { cancel(); return }
        cancel()
        failed?(message)
    }

    private func stopMic() {
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        request?.endAudio()
        request = nil
        level?(0)
    }

    func finish(_ reason: Finish = .manual) {
        guard let mode, !mode.monitoring, finishReason == nil else { return }
        guard engine != nil else { fail("录音尚未开始，请重试。"); return }
        finishReason = reason
        timeout?.invalidate()
        stopMic()
        if clip != nil && task == nil { deliverRecording(); return }
        let token = session
        // Allow a final routing hint after the tap closes. Only dictation requires it.
        timeout = Timer.scheduledTimer(withTimeInterval: clip == nil ? 3 : 0.6, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, token == self.session else { return }
                if self.clip != nil { self.deliverRecording() }
                else { self.fail("未收到完整转写，可直接编辑输入框中的文字。") }
            }
        }
    }

    private func deliverRecording() {
        guard let clip, let finishReason else { return }
        let text = hint
        cancel()
        do { recording?(try clip.wav(), text, finishReason) }
        catch { failed?(error.localizedDescription) }
    }

    func cancel() {
        session += 1
        timeout?.invalidate()
        timeout = nil
        if mode?.monitoring == true { monitorChanged?(false) }
        mode = nil
        clip = nil
        finishReason = nil
        hint = ""
        stopMic()
        task?.cancel()
        task = nil
        reading = nil
        reader.stopSpeaking(at: .immediate)
    }

    func say(_ text: String) {
        cancel()
        reader.delegate = self
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        reading = utterance
        reader.speak(utterance)
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.reading === utterance else { return }
            self.reading = nil
            self.onReadEnd?()
        }
    }
}

enum Screen {
    static func read(_ cg: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: cg).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }

    static func authorize() throws {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw DeskError("需要「屏幕与系统音频录制」权限。允许后请重启 Apxel Live，或直接导入图片。")
        }
    }

    static func frame(for pid: pid_t) async throws -> NSImage {
        let list = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let w = list.windows.first(where: {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 100 && $0.frame.height > 100
        }) else { throw DeskError("没有可读取的目标窗口。") }
        let filter = SCContentFilter(desktopIndependentWindow: w)
        let config = SCStreamConfiguration()
        let factor = min(2, 1600 / max(w.frame.width, w.frame.height))
        config.width = Int(w.frame.width * factor)
        config.height = Int(w.frame.height * factor)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return NSImage(cgImage: image, size: w.frame.size)
    }

    static func load(_ url: URL) throws -> NSImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048
              ] as CFDictionary) else { throw DeskError("无法读取这张图片。") }
        return NSImage(cgImage: cg, size: .zero)
    }
}
