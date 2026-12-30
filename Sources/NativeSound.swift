import AVFoundation

// The tap owns one continuous converter. Recreating it for each buffer loses the fractional phase.
final class NativePCM {
    private let converter: AVAudioConverter
    private let chunk: AVAudioPCMBuffer
    private let converted: AVAudioPCMBuffer
    private var samples = Data()
    private var speechSamples = 0
    private(set) var voiceStarted = false
    private static let inputRate = 16_000
    private static let frameBytes = inputRate * 2
    static let output = AVAudioFormat(standardFormatWithSampleRate:24_000, channels:1)!
    static let maxPlayback = 8 * 24_000

    init(input: AVAudioFormat) throws {
        guard input.sampleRate.isFinite, input.sampleRate > 0, input.channelCount > 0,
              let format = AVAudioFormat(commonFormat:.pcmFormatInt16, sampleRate:Double(Self.inputRate),
                                         channels:1, interleaved:true),
              let converter = AVAudioConverter(from:input,to:format),
              let chunk = AVAudioPCMBuffer(pcmFormat:input,frameCapacity:4096),
              let buffer = AVAudioPCMBuffer(pcmFormat:format, frameCapacity:AVAudioFrameCount(Self.inputRate + 1)) else {
            throw DeskError("麦克风格式无法转换为模型输入。")
        }
        converter.primeMethod = .none
        self.converter = converter
        self.chunk = chunk
        converted = buffer
    }

    func append(_ input: AVAudioPCMBuffer) throws -> Data? {
        voiceStarted = false
        guard input.format == converter.inputFormat, Double(input.frameLength) <= input.format.sampleRate else {
            throw DeskError("麦克风格式或分块发生变化，已停止录音。")
        }
        guard input.frameLength > 0 else { return nil }
        var offset: AVAudioFrameCount = 0
        var error: NSError?
        let status = converter.convert(to:converted,error:&error) { [chunk] requested, state in
            guard offset < input.frameLength, requested > 0 else { state.pointee = .noDataNow; return nil }
            state.pointee = .haveData
            if offset == 0, input.frameLength <= requested {
                offset = input.frameLength
                return input
            }
            // AVAudioConverter can silently discard excess frames beyond its packet request.
            let count = min(requested, chunk.frameCapacity, input.frameLength - offset)
            chunk.frameLength = count
            let stride = Int(input.format.streamDescription.pointee.mBytesPerFrame)
            let source = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
            for (i, target) in UnsafeMutableAudioBufferListPointer(chunk.mutableAudioBufferList).enumerated() {
                target.mData!.copyMemory(from:source[i].mData! + Int(offset) * stride, byteCount:Int(count) * stride)
            }
            offset += count
            return chunk
        }
        guard offset == input.frameLength, status == .inputRanDry, let data = converted.int16ChannelData?[0] else {
            throw DeskError("麦克风采样转换失败。")
        }
        // Detect sustained near-end energy on the echo-cancelled tap, before
        // accumulating a full model second. A short transient cannot stop playback.
        let length = Int(converted.frameLength)
        if length > 0 {
            var power = 0.0
            for i in 0..<length { power += Double(data[i]) * Double(data[i]) }
            let before = speechSamples
            speechSamples = power > Double(length) * 820 * 820 ? min(1280,before+length) : 0
            voiceStarted = before < 1280 && speechSamples == 1280
        }
        samples.append(UnsafeRawPointer(data).assumingMemoryBound(to:UInt8.self), count:Int(converted.frameLength)*2)
        guard samples.count >= Self.frameBytes else { return nil }
        let frame = Data(samples.prefix(Self.frameBytes))
        samples = Data(samples.dropFirst(Self.frameBytes))
        return frame
    }

    static func playback(_ pcm: Data) throws -> AVAudioPCMBuffer {
        guard !pcm.isEmpty, pcm.count.isMultiple(of:2), pcm.count <= maxPlayback*2,
              let buffer = AVAudioPCMBuffer(pcmFormat:output,frameCapacity:AVAudioFrameCount(pcm.count/2)),
              let values = buffer.floatChannelData?[0] else { throw DeskError("模型返回了无效的语音数据。") }
        buffer.frameLength = buffer.frameCapacity
        pcm.withUnsafeBytes { bytes in
            for sample in 0..<pcm.count/2 {
                let raw = bytes.loadUnaligned(fromByteOffset:sample*2,as:Int16.self)
                values[sample] = Float(Int16(littleEndian:raw)) / 32768
            }
        }
        return buffer
    }
}

@MainActor final class NativeSound {
    var onFrame: ((Data) -> Void)?
    var onVoiceStart: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var playing: Bool { queued > 0 }

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var receiver: Task<Void,Never>?
    private var observer: NSObjectProtocol?
    private var session = 0
    private var playback = 0
    private var queued = 0

    func start() async throws {
        stop()
        let token = session
        let permitted = await AVCaptureDevice.requestAccess(for:.audio)
        try Task.checkCancellation()
        guard session == token else { throw CancellationError() }
        guard permitted else { throw DeskError("请在系统设置中允许 Apxel Live 使用麦克风。") }
        let audio = AVAudioEngine()
        let input = audio.inputNode
        try input.setVoiceProcessingEnabled(true)
        guard input.isVoiceProcessingEnabled, !input.isVoiceProcessingBypassed,
              audio.outputNode.isVoiceProcessingEnabled, let device = AVCaptureDevice.default(for:.audio)?.uniqueID else {
            throw DeskError("当前音频设备不支持回声消除，请检查麦克风和扬声器。")
        }
        let pcm = try NativePCM(input:input.outputFormat(forBus:0))
        let node = AVAudioPlayerNode()
        audio.attach(node)
        audio.connect(node,to:audio.mainMixerNode,format:NativePCM.output)
        enum Input { case voice, frame(Data) }
        let (frames,writer) = AsyncThrowingStream<Input,Error>.makeStream(bufferingPolicy:.bufferingOldest(4))
        input.installTap(onBus:0,bufferSize:2048,format:nil) { buffer,_ in
            do {
                let frame = try pcm.append(buffer)
                if pcm.voiceStarted { _ = writer.yield(.voice) }
                if let frame, case .dropped = writer.yield(.frame(frame)) {
                    writer.finish(throwing:DeskError("音频接收过慢，已停止录音。"))
                }
            } catch { writer.finish(throwing:error) }
        }
        engine = audio
        player = node
        observer = NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,
                                                            object:audio, queue:nil) { [weak self] _ in
            Task { @MainActor in self?.fail("音频设备已变化，请重新开始对话。",token) }
        }
        do { try audio.start() }
        catch { stop(); throw error }
        receiver = Task { [weak self] in
            do {
                for try await frame in frames {
                    guard let self, session == token else { return }
                    guard audio.isRunning, input.isVoiceProcessingEnabled, !input.isVoiceProcessingBypassed,
                          AVCaptureDevice.default(for:.audio)?.uniqueID == device else {
                        throw DeskError("音频设备已变化，请重新开始对话。")
                    }
                    switch frame {
                    case .voice: if playing { onVoiceStart?() }
                    case .frame(let pcm): onFrame?(pcm)
                    }
                }
            } catch { self?.fail(error.localizedDescription,token) }
        }
    }

    private func fail(_ message: String, _ token: Int) {
        guard session == token else { return }
        stop()
        onFailure?(message)
    }

    func play(_ pcm: Data) throws {
        guard !pcm.isEmpty else { return }
        guard let player, engine?.isRunning == true else { throw DeskError("语音会话未启动。") }
        let buffer = try NativePCM.playback(pcm)
        let count = Int(buffer.frameLength)
        guard queued + count <= NativePCM.maxPlayback else { throw DeskError("语音播放积压，请重新开始对话。") }
        let token = playback
        queued += count
        player.scheduleBuffer(buffer, completionCallbackType:.dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.playback == token else { return }
                self.queued -= count
            }
        }
        if !player.isPlaying { player.play() }
    }

    func interrupt() {
        playback += 1
        queued = 0
        player?.stop()
    }

    func stop() {
        session += 1
        interrupt()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        receiver?.cancel()
        receiver = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus:0)
        player = nil
        engine = nil
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        receiver?.cancel()
        engine?.stop()
    }
}
