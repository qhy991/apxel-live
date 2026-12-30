import Foundation

// A request ends only when both the model decision and its matching vocoder unit arrive.
struct DuplexReply {
    struct Header: Decodable {
        let event: String
        let seq, input, output, ms: Int?
        let text, model: String?
        let final: Bool?
        let samples: Int
    }
    enum Request { case start, frame(Int), cut(Int) }
    let header: Header
    let pcm: Data

    static func read(_ pipe: FileHandle, for request: Request) throws -> Self {
        let invalid = DeskError("原生语音返回的数据不完整或顺序异常，已停止。")
        func exact(_ count: Int) throws -> Data {
            var bytes = Data()
            while bytes.count < count {
                guard let part = try pipe.read(upToCount:count-bytes.count), !part.isEmpty else {
                    throw DeskError("本机 5.5 语音进程已退出，请检查模型和可用内存。")
                }
                bytes.append(part)
            }
            return bytes
        }
        let size = try exact(4).withUnsafeBytes { Int(UInt32(littleEndian:$0.loadUnaligned(as:UInt32.self))) }
        guard (1...16384).contains(size),
              let h = try? JSONDecoder().decode(Header.self,from:exact(size)),
              (0...NativePCM.maxPlayback).contains(h.samples) else { throw invalid }
        switch request {
        case .start:
            if h.event == "busy" { throw DeskError("其他任务正在使用本机模型，请稍后再试。") }
            guard h.event == "ready", h.model == "MiniCPM-o-5_5-Q4_K_M.gguf",
                  h.input == 16000, h.output == 24000, h.samples == 0 else { throw invalid }
        case .frame(let seq):
            if h.event == "full" { throw DeskError("对话已达到模型上下文上限，请开始新对话。") }
            guard h.seq == seq, h.final != nil, h.text != nil, let ms = h.ms, ms >= 0,
                  h.event == "speak" || (h.event == "listen" && h.text == "") else { throw invalid }
        case .cut(let seq):
            guard h.event == "cut", h.seq == seq, h.samples == 0 else {
                throw DeskError("模型未能清除被打断的回答，已结束本轮。")
            }
        }
        return Self(header:h,pcm:try exact(h.samples*2))
    }
}

@MainActor final class DuplexWorker {
    private let child = Process()
    private let input = Pipe(), output = Pipe()
    private let queue = DispatchQueue(label:"com.apxel.Desk.NativeSpeech",qos:.userInitiated)
    private var seq = 0

    func start() async throws {
        let profile = MiniCPMProfile.v55
        try profile.requireReady(nativeSpeech:true)
        guard let bin = Bundle.main.executableURL?.deletingLastPathComponent(),
              let ref = Bundle.main.url(forResource:"duplex-ref",withExtension:"wav") else {
            throw DeskError("缺少 5.5 原生语音参考音频。")
        }
        let fm = FileManager.default
        let lock = fm.temporaryDirectory.appendingPathComponent("com.apxel.Desk.VoiceLocal.lock")
        child.executableURL = bin.appendingPathComponent("desk-omni55")
        child.arguments = [fm.homeDirectoryForCurrentUser.appendingPathComponent(profile.modelDirectory).path,
                           "--duplex",ref.path,lock.path]
        child.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin","LC_ALL":"C"]
        child.currentDirectoryURL = fm.temporaryDirectory
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        try child.run()
        _ = try await exchange(Data(),.start)
    }

    func send(_ pcm: Data) async throws -> DuplexReply {
        guard pcm.count == 32000 else { throw DeskError("输入必须是 1 秒的 16 kHz 单声道音频。") }
        seq += 1
        return try await exchange(Data([0x41])+pcm,.frame(seq))
    }

    func cut() async throws { _ = try await exchange(Data([0x58]),.cut(seq)) }

    private func exchange(_ message: Data, _ request: DuplexReply.Request) async throws -> DuplexReply {
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        let timeout = Task { [weak self] in
            try await Task.sleep(for:.seconds(MiniCPMProfile.v55.timeout))
            self?.stop()
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    if !message.isEmpty { try writer.write(contentsOf:message) }
                    continuation.resume(returning:try DuplexReply.read(reader,for:request))
                } catch { continuation.resume(throwing:error) }
            }
        }
    }

    func stop() {
        // End the isolated child even when inference is blocked in a long prefill.
        if child.isRunning { child.terminate() }
    }
}
