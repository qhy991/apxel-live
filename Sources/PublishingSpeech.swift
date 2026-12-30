import AVFoundation
import Speech

@MainActor
final class LocalSpeech: NSObject, AVSpeechSynthesizerDelegate {
    var onTurnStart: (() -> Void)?
    var onTranscript: ((String, Bool) -> Void)?
    var onListening: ((Bool) -> Void)?
    var onFailure: ((String) -> Void)?
    var shouldInterrupt: ((String) -> Bool)?
    var speaking: Bool { reading != nil }

    private let reader = AVSpeechSynthesizer()
    private var reading: AVSpeechUtterance?
    private var echo: String?
    private var tail: Task<Void, Never>?
    private var generation = 0
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var deadline: Task<Void, Never>?
    private var overlappingPrompt: String?
    private var interrupted = false
    private var ending = false

    func listen() {
        guard engine == nil else { return }
        generation += 1
        let token = generation
        Task { [weak self] in
            guard self?.generation == token else { return }
            let microphone = await AVCaptureDevice.requestAccess(for: .audio)
            guard self?.generation == token else { return }
            guard microphone else { self?.fail("麦克风未授权，请用文字或按钮操作。"); return }
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                _ = await withCheckedContinuation { response in
                    SFSpeechRecognizer.requestAuthorization { response.resume(returning: $0) }
                }
            }
            guard let self, generation == token else { return }
            guard SFSpeechRecognizer.authorizationStatus() == .authorized,
                  let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
                  recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
                fail("本机中文听写不可用，请用文字或按钮操作。")
                return
            }
            let audio = AVAudioEngine()
            do {
                try audio.inputNode.setVoiceProcessingEnabled(true)
                guard audio.inputNode.isVoiceProcessingEnabled, !audio.inputNode.isVoiceProcessingBypassed,
                      audio.inputNode.outputFormat(forBus: 0).sampleRate > 0,
                      audio.inputNode.outputFormat(forBus: 0).channelCount > 0 else {
                    fail("麦克风无法消除回声，请用文字或按钮操作。")
                    return
                }
                self.engine = audio
                self.recognizer = recognizer
                restartTurn()
                guard generation == token, engine === audio else { return }
                try audio.start()
                onListening?(true)
            } catch { fail("无法启动语音监听，请用文字或按钮操作。") }
        }
    }

    func restartTurn() {
        endTurn()
        guard let engine, let recognizer else { return }
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = true
        next.shouldReportPartialResults = true
        request = next
        overlappingPrompt = echo
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            next.append(buffer)
        }
        task = recognizer.recognitionTask(with: next) { [weak self, weak next] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal == true
            let failed = error != nil
            DispatchQueue.main.async {
                guard let self, let next, self.request === next else { return }
                if failed && !self.ending {
                    self.fail("本机听写已中断，请用文字或按钮操作。")
                } else if failed {
                    self.restartTurn()
                } else {
                    self.receive(text, final: final)
                }
            }
        }
        armDeadline(after: .seconds(45))
        onTurnStart?()
    }

    // Silence closes the audio stream. Only a recognizer final can complete a command.
    private func armDeadline(after interval: Duration) {
        deadline?.cancel()
        deadline = Task { [weak self, weak request] in
            do { try await Task.sleep(for: interval) } catch { return }
            guard let self, let request, self.request === request else { return }
            if ending { restartTurn(); return }
            ending = true
            engine?.inputNode.removeTap(onBus: 0)
            request.endAudio()
            armDeadline(after: .seconds(2))
        }
    }

    nonisolated static func permitsOverlap(_ transcript: String, prompt: String, interruption: Bool) -> Bool {
        func normalized(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let heard = normalized(transcript), spoken = normalized(prompt)
        return interruption && !heard.isEmpty && !heard.contains("确认") &&
            !spoken.contains(heard) && !heard.contains(spoken)
    }

    private func receive(_ text: String, final: Bool) {
        guard let current = request else { return }
        if !final && !ending && !text.isEmpty { armDeadline(after: .milliseconds(1200)) }
        if let prompt = overlappingPrompt {
            let interrupt = shouldInterrupt?(text) == true
            guard request === current else { return }
            guard Self.permitsOverlap(text, prompt: prompt, interruption: interrupt) else {
                if final { restartTurn() }
                return
            }
            interrupted = true
            silence()
        }
        if !text.isEmpty { onTranscript?(text, final) }
        if final && request === current { restartTurn() }
    }

    private func endTurn() {
        deadline?.cancel()
        deadline = nil
        let previous = request
        request = nil
        if let previous, !ending {
            engine?.inputNode.removeTap(onBus: 0)
            previous.endAudio()
        }
        task?.cancel()
        task = nil
        overlappingPrompt = nil
        interrupted = false
        ending = false
    }

    private func fail(_ message: String) {
        stop()
        onFailure?(message)
    }

    func stop() {
        generation += 1
        endTurn()
        engine?.stop()
        engine = nil
        recognizer = nil
        silence()
        tail?.cancel()
        tail = nil
        echo = nil
        onListening?(false)
    }

    nonisolated static func utterance(_ text: String) -> AVSpeechUtterance {
        let speech = AVSpeechUtterance(string: text)
        let preferred = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == "zh-CN" && $0.gender == .female &&
                $0.quality.rawValue >= AVSpeechSynthesisVoiceQuality.enhanced.rawValue }
            .max { $0.quality.rawValue < $1.quality.rawValue }
        speech.voice = preferred ?? AVSpeechSynthesisVoice(language: "zh-CN")
        return speech
    }

    func say(_ text: String) {
        guard !text.isEmpty else { return }
        silence()
        tail?.cancel()
        reader.delegate = self
        let speech = Self.utterance(text)
        reading = speech
        echo = text
        reader.speak(speech)
        // Results overlapping an earlier prompt must never be checked against a replacement prompt.
        if overlappingPrompt != nil { restartTurn() }
        else if request != nil { overlappingPrompt = text }
    }

    func silence() {
        guard reading != nil else { return }
        reading = nil
        reader.stopSpeaking(at: .immediate)
        clearEcho()
    }

    private func clearEcho() {
        tail?.cancel()
        tail = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard let self, reading == nil else { return }
            echo = nil
            // A late recognition result can include the spoken prompt even after speech ends.
            if !interrupted && overlappingPrompt != nil { restartTurn() }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, reading === utterance else { return }
            reading = nil
            clearEcho()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        speechSynthesizer(synthesizer, didFinish: utterance)
    }
}
