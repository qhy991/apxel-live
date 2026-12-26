import AppKit

struct DeskError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@MainActor
final class Inference {
    enum Update {
        case partial(String), done(String), failed(String)
    }
    private var child: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var pending: Data?
    private var response: ((Update) -> Void)?
    private var timer: Timer?
    private enum Route { case local, vision, voice }
    private var route = Route.local
    private var remote: Bool { route != .local }
    private var idle: Timer?
    static var checkpoint: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["Models/Qwen3-0.6B", "Research/checkpoints/Qwen3-0.6B-c1899de2"]
            .map { home.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("model.safetensors").path) }
    }

    func ask(_ messages: [[String: String]], limit: Int = 320, receive: @escaping (Update) -> Void) {
        start(["messages": messages, "max_tokens": limit], route: .local, receive: receive)
    }

    static let localVision: String? = {
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Research/minicpm-o/perf/desk-minicpm.py").path
        return FileManager.default.isReadableFile(atPath: path) ? path : nil
    }()

    func vision(_ image: Data, question: String, receive: @escaping (Update) -> Void) {
        start(["image": image.base64EncodedString(), "question": question], route: .vision, receive: receive)
    }

    func voice(_ wav: Data, image: Data, receive: @escaping (Update) -> Void) {
        start(["audio": wav.base64EncodedString(), "image": image.base64EncodedString()], route: .voice, receive: receive)
    }

    private func start(_ request: [String: Any], route: Route, receive: @escaping (Update) -> Void) {
        idle?.invalidate()
        if response != nil || route != self.route || route == .vision || child?.isRunning != true { cancel() }
        self.route = route
        response = receive
        do {
            let data = try JSONSerialization.data(withJSONObject: request) + Data([10])
            guard data.count < (remote ? 16 * 1024 * 1024 : 128 * 1024) else {
                throw DeskError("输入过长，请缩短内容。")
            }
            timer = Timer.scheduledTimer(withTimeInterval: remote ? 100 : 50, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.fail("等待模型超时，请重试。") }
            }
            if let input, child?.isRunning == true {
                write(data, to: input)
                return
            }
            let p = Process(), stdin = Pipe(), stdout = Pipe()
            if remote {
                let script = route == .voice ? "desk-voice.py" : "desk-minicpm.py"
                if let base = Self.localVision {
                    let path = URL(fileURLWithPath: base).deletingLastPathComponent().appendingPathComponent(script).path
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                    p.arguments = [path]
                } else {
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
                    p.arguments = ["-T", "-C", "-o", "BatchMode=yes", "-o", "ConnectTimeout=16", "-o", "ClearAllForwardings=yes",
                                   "mac-studio6", "/usr/bin/python3 ~/Research/minicpm-o/perf/" + script]
                }
            } else {
                guard let root = Self.checkpoint else { throw DeskError("未找到本机模型，请检查 ~/Models/Qwen3-0.6B。") }
                p.executableURL = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("DeskBrain")
                p.arguments = [root.path]
            }
            p.standardInput = stdin
            p.standardOutput = stdout
            p.standardError = FileHandle.standardError
            let reader = stdout.fileHandleForReading
            reader.readabilityHandler = { [weak self] handle in
                let bytes = handle.availableData
                if bytes.isEmpty { handle.readabilityHandler = nil }
                DispatchQueue.main.async {
                    guard let self, self.output === handle else { return }
                    if bytes.isEmpty {
                        if self.response != nil {
                            self.fail(self.remote ? "无法连接 Mac Studio，请检查 Tailscale 和 SSH。" : "推理进程退出，请检查本机模型和可用内存。")
                        } else { self.cancel() }
                    } else { self.consume(bytes) }
                }
            }
            child = p
            output = reader
            input = stdin.fileHandleForWriting
            try p.run()
            if remote { write(data, to: stdin.fileHandleForWriting) } else { pending = data }
        } catch { fail(error.localizedDescription) }
    }

    private func write(_ data: Data, to file: FileHandle) {
        let close = route == .vision
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try file.write(contentsOf: data)
                if close { try file.close() }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    if self?.input === file { self?.fail("无法发送本次推理请求。") }
                }
            }
        }
    }

    private func consume(_ bytes: Data) {
        buffer.append(bytes)
        if buffer.count > 1024 * 1024 { fail("推理返回过长。"); return }
        while let index = buffer.firstIndex(of: 10) {
            let line = buffer.prefix(upTo: index)
            buffer.removeSubrange(...index)
            guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let kind = event["event"] as? String else { fail("模型返回格式无效。"); return }
            let text = event["text"] as? String ?? ""
            switch kind {
            case "ready":
                guard !remote, let input, let data = pending else { fail("模型初始化异常。"); return }
                pending = nil
                write(data, to: input)
            case "partial":
                guard !remote else { fail("未知的 Studio 返回格式。"); return }
                response?(.partial(text))
            case "done":
                if remote {
                    guard let model = event["model"] as? String, model == "MiniCPM-o-4_5-Q4_K_M.gguf",
                          let tokens = event["prefill"] as? Int, tokens > 0,
                          let images = event["images"] as? Int, images > 0 else {
                        fail("无法确认 MiniCPM-o 4.5 推理结果，已停止。")
                        return
                    }
                    if route == .voice {
                        guard event["audio"] as? Bool == true, event["selector"] as? String == "apxinf-mlx" else {
                            fail("语音推理缺少音频或动作选择结果，已停止。")
                            return
                        }
                    }
                    if CommandLine.arguments.dropFirst().first?.hasPrefix("--check") == true {
                        let wait = event["wait_ms"] as? Int ?? -1
                        let run = event["run_ms"] as? Int ?? -1
                        print("route=\(route) warm=\(event["warm"] as? Bool ?? false) model=\(model) tokens=\(tokens) images=\(images) wait_ms=\(wait) run_ms=\(run) raw=\(text.debugDescription)")
                    }
                }
                timer?.invalidate()
                let cb = response
                response = nil
                if route == .vision { cancel() } else {
                    idle = Timer.scheduledTimer(withTimeInterval: route == .voice ? 90 : 120, repeats: false) { [weak self] _ in
                        Task { @MainActor in if self?.response == nil { self?.cancel() } }
                    }
                }
                cb?(.done(text))
            case "error": fail(text)
            default: fail("无法识别模型事件。")
            }
        }
    }

    private func fail(_ text: String) {
        let cb = response
        cancel()
        cb?(.failed(text))
    }

    func cancel() {
        idle?.invalidate()
        timer?.invalidate()
        response = nil
        pending = nil
        buffer.removeAll()
        output?.readabilityHandler = nil
        output = nil
        try? input?.close()
        input = nil
        if let p = child, p.isRunning { p.terminate() }
        child = nil
    }
}
