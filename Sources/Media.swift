import AppKit
import AVFoundation
import Speech
import Vision
import ScreenCaptureKit

@MainActor
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    private var engine: AVAudioEngine?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var session = 0
    private let reader = AVSpeechSynthesizer()
    private var reading: AVSpeechUtterance?
    private var timeout: Timer?
    var onReadEnd: (() -> Void)?
    var level: ((Double) -> Void)?
    var transcript: ((String, Bool) -> Void)?
    var failed: ((String) -> Void)?

    func listen() {
        cancel()
        let token = session
        Task { [self] in
            let permitted = await AVCaptureDevice.requestAccess(for: .audio)
            guard session == token else { return }
            guard permitted else { failed?("请在系统设置的「麦克风」中允许 Apxel Desk。"); return }
            let authorization = await withCheckedContinuation { reply in
                SFSpeechRecognizer.requestAuthorization { reply.resume(returning: $0) }
            }
            guard session == token else { return }
            guard authorization == .authorized else {
                failed?("请在系统设置的「语音识别」中允许 Apxel Desk。"); return
            }
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
                  recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
                failed?("未能启用本机中文听写。请在系统设置下载中文听写资源，或使用键盘。"); return
            }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            let engine = AVAudioEngine()
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.channelCount > 0 && format.sampleRate > 0 else { failed?("没有可用的麦克风。"); return }
            node.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
                request.append(buffer)
                if let data = buffer.floatChannelData?.pointee {
                    var peak: Float = 0
                    for i in stride(from: 0, to: Int(buffer.frameLength), by: 8) { peak = max(peak, abs(data[i])) }
                    let volume = min(1, Double(peak) * 4)
                    DispatchQueue.main.async { if self?.session == token { self?.level?(volume) } }
                }
            }
            self.engine = engine
            self.request = request
            do { try engine.start() } catch { cancel(); failed?("麦克风启动失败。"); return }
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self, self.session == token else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        if result.isFinal { self.cancel() }
                        self.transcript?(text, result.isFinal)
                    } else if error != nil { self.cancel(); self.failed?("没听清楚，请再试一次或输入文字。") }
                }
            }
            timeout = Timer.scheduledTimer(withTimeInterval: 40, repeats: false) { [weak self] _ in
                Task { @MainActor in if self?.session == token { self?.finish() } }
            }
        }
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
    func finish() {
        timeout?.invalidate()
        stopMic()
        let token = session
        timeout = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, token == self.session else { return }
                self.cancel()
                self.failed?("未收到完整转写，可直接编辑输入框中的文字。")
            }
        }
    }
    func cancel() {
        session += 1
        timeout?.invalidate()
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
            throw DeskError("需要「屏幕与系统音频录制」权限。允许后请重启 Apxel Desk，或直接导入图片。")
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
