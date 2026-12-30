import AppKit

struct DeskError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum MiniCPMProfile: String, CaseIterable {
    case v45 = "4.5", v55 = "5.5"

    private static let key = "MiniCPMVersion"
    static var preferred: Self {
        get { UserDefaults.standard.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .v45 }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    var name: String { "MiniCPM-o " + rawValue }
    private var prefix: String { "MiniCPM-o-" + rawValue.replacingOccurrences(of: ".", with: "_") }
    private var backend: String { self == .v55 ? "llama.cpp-omni" : "apxinf-metal" }
    var label: String { "\(name) · \(backend)" }
    var timeout: TimeInterval { self == .v55 ? 300 : 120 }

    func matches(model: String?, backend: String?, selector: String?, layers: Int?) -> Bool {
        model == prefix + "-Q4_K_M.gguf" && backend == self.backend &&
            selector == (self == .v55 ? "greedy" : "apxinf-mlx") && layers == (self == .v55 ? 40 : 36)
    }

    var modelDirectory: String { "Models/\(prefix)-gguf" }

    func requireReady(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                      executable: URL? = Bundle.main.executableURL, nativeSpeech: Bool = false) throws {
        guard self == .v55 else { return }
        guard let engine = executable?.deletingLastPathComponent().appendingPathComponent("desk-omni55").resolvingSymlinksInPath(),
              (try? engine.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isExecutableFile(atPath: engine.path) else {
            throw DeskError("缺少 desk-omni55，请安装带有 MiniCPM-o 5.5 引擎的 Apxel。")
        }
        let folder = modelDirectory
        var files = [("\(prefix)-Q4_K_M.gguf", 21_166_323_776),
                     ("vision/\(prefix)-vision-F16.gguf", 1_106_898_496),
                     ("audio/\(prefix)-audio-F16.gguf", 630_791_392)]
        if nativeSpeech {
            files += [("tts/\(prefix)-projector-F16.gguf", 4_331_808),
                      ("tts/\(prefix)-tts-F16.gguf", 837_197_888),
                      ("token2wav-gguf/causal_hift.gguf", 83_079_104),
                      ("token2wav-gguf/encoder.gguf", 151_338_848),
                      ("token2wav-gguf/flow_extra.gguf", 13_663_232),
                      ("token2wav-gguf/flow_matching.gguf", 458_250_144),
                      ("token2wav-gguf/prompt_cache.gguf", 211_612_928)]
        }
        for (path, size) in files {
            let url = home.appendingPathComponent(folder).appendingPathComponent(path).resolvingSymlinksInPath()
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey, .fileSizeKey]),
                  info.isRegularFile == true, info.isReadable == true, info.fileSize == size else {
                throw DeskError("5.5 权重缺失或不完整，请检查 ~/\(folder)/\(path)，传输完成后重试。")
            }
        }
    }

    func environment(streaming: Bool) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["APXEL_MINICPM"] = rawValue
        environment["APXEL_STREAM_LAYERS"] = self == .v45 && streaming ? "1" : nil
        return environment
    }
}

@MainActor
final class Inference {
    private(set) var profile = MiniCPMProfile.preferred
    static let supportsLayerStreaming = Bundle.main.object(forInfoDictionaryKey: "ApxelSupportsStreamedLayers") as? Bool == true
    private static let lowMemoryKey = "MiniCPMLowMemoryMode"
    private(set) var lowMemoryMode = Inference.prefersLayerStreaming()

    static func prefersLayerStreaming(defaultingTo automatic: Bool = false) -> Bool {
        guard supportsLayerStreaming else { return false }
        let defaults = UserDefaults.standard
        return defaults.object(forKey: lowMemoryKey) == nil ? automatic : defaults.bool(forKey: lowMemoryKey)
    }

    func selectProfile(_ next: MiniCPMProfile) throws {
        guard response == nil else { throw DeskError("请等待当前推理完成。") }
        try next.requireReady()
        guard next != profile else { return }
        if route.usesMiniCPM { cancel() }
        profile = next
        MiniCPMProfile.preferred = next
    }

    func setLowMemoryMode(_ enabled: Bool) {
        guard Self.supportsLayerStreaming, response == nil, enabled != lowMemoryMode else { return }
        if route.usesMiniCPM { cancel() }
        lowMemoryMode = enabled
        UserDefaults.standard.set(enabled, forKey: Self.lowMemoryKey)
    }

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
    private enum Route {
        case qwen, vision, voice, agent
        var usesMiniCPM: Bool { self != .qwen }
    }
    private var route = Route.qwen
    private var idle: Timer?
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask:.critical, queue:.main)

    init() {
        pressure.setEventHandler { [weak self] in
            guard let self, self.route.usesMiniCPM, self.child != nil else { return }
            self.fail("系统内存压力过高，已释放本地模型。请稍后继续。")
        }
        pressure.resume()
    }

    deinit { pressure.cancel() }
    private static var checkpoint: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["Models/Qwen3-0.6B", "Research/checkpoints/Qwen3-0.6B-c1899de2"]
            .map { home.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("model.safetensors").path) }
    }

    func ask(_ messages: [[String: String]], limit: Int = 320, receive: @escaping (Update) -> Void) {
        start(["messages": messages, "max_tokens": limit], route: .qwen, receive: receive)
    }

    func vision(_ image: Data, question: String, receive: @escaping (Update) -> Void) {
        start(["image": image.base64EncodedString(), "question": question], route: .vision, receive: receive)
    }

    func voice(_ wav: Data, image: Data, receive: @escaping (Update) -> Void) {
        start(["audio": wav.base64EncodedString(), "image": image.base64EncodedString()], route: .voice, receive: receive)
    }

    func plan(_ jpeg: Data, prompt: String) async throws -> String {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            start(["image":jpeg.base64EncodedString(), "question":prompt, "agent":true],route:.agent) { update in
                switch update {
                case .done(let line): continuation.resume(returning:line)
                case .failed(let reason): continuation.resume(throwing:DeskError(reason))
                case .partial: break
                }
            }
        }
    }

    private func start(_ request: [String: Any], route: Route, receive: @escaping (Update) -> Void) {
        idle?.invalidate()
        idle = nil
        if response != nil || route.usesMiniCPM != self.route.usesMiniCPM || child?.isRunning != true { cancel() }
        self.route = route
        response = receive
        do {
            let data = try JSONSerialization.data(withJSONObject: request) + Data([10])
            guard data.count < (route.usesMiniCPM ? 16 * 1024 * 1024 : 128 * 1024) else {
                throw DeskError("输入过长，请缩短内容。")
            }
            let timeout = route.usesMiniCPM ? profile.timeout : 120
            timer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] fired in
                MainActor.assumeIsolated {
                    guard self?.timer === fired else { return }
                    self?.fail("等待模型超时，请重试。")
                }
            }
            if let input, child?.isRunning == true {
                write(data, to: input)
                return
            }
            let file = try launch(preload:false)
            if route.usesMiniCPM { write(data, to:file) } else { pending = data }
        } catch { fail(error.localizedDescription) }
    }

    func prepareVoice() {
        guard profile == .v45, !lowMemoryMode, response == nil else { return }
        if !route.usesMiniCPM || child?.isRunning != true {
            cancel()
            route = .voice
            do { _ = try launch(preload:true) }
            catch { cancel(); return }
        }
        releaseWhenIdle()
    }

    private func launch(preload: Bool) throws -> FileHandle {
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        if route.usesMiniCPM {
            try profile.requireReady()
            guard let script = Bundle.main.url(forResource:"voice",withExtension:"py") else {
                throw DeskError("本机 MiniCPM-o 推理组件缺失，请重新安装应用。")
            }
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = ["-I", "-u", script.path] + (preload ? ["--preload"] : [])
            p.environment = profile.environment(streaming: lowMemoryMode)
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
                        self.fail("本机推理进程退出，请检查模型文件和可用内存。")
                    } else { self.cancel() }
                } else { self.consume(bytes) }
            }
        }
        child = p
        output = reader
        input = stdin.fileHandleForWriting
        try p.run()
        return stdin.fileHandleForWriting
    }

    private func write(_ data: Data, to file: FileHandle) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try file.write(contentsOf: data)
            } catch {
                DispatchQueue.main.async { [weak self] in
                    if self?.input === file { self?.fail("无法写入本机推理请求。") }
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
                guard route == .qwen, let input, let data = pending else { fail("模型初始化异常。"); return }
                pending = nil
                write(data, to: input)
            case "partial":
                guard route == .qwen else { fail("MiniCPM-o 返回格式异常。"); return }
                response?(.partial(text))
            case "done", "limit":
                if kind == "limit" && !route.usesMiniCPM { fail("模型返回格式无效。"); return }
                if kind == "done" && route.usesMiniCPM {
                    guard let model = event["model"] as? String, let backend = event["backend"] as? String,
                          profile.matches(model:model, backend:backend, selector:event["selector"] as? String,
                                          layers:event["layers"] as? Int),
                          let tokens = event["prefill"] as? Int, tokens > 0,
                          let images = event["images"] as? Int, images > 0 else {
                        fail("无法确认本机推理来自 \(profile.label)，已停止。")
                        return
                    }
                    if route == .voice && event["audio"] as? Bool != true {
                        fail("未确认模型处理过录音，已停止。")
                        return
                    }
                    if CommandLine.arguments.dropFirst().first?.hasPrefix("--check") == true {
                        let layers = event["layers"] as? Int ?? -1
                        let run = event["run_ms"] as? Int ?? -1
                        print("route=\(route) backend=\(backend) worker=\(child?.processIdentifier ?? -1) warm=\(event["warm"] as? Bool ?? false) model=\(model) tokens=\(tokens) images=\(images) layers=\(layers) run_ms=\(run) raw=\(text.debugDescription)")
                    }
                }
                timer?.invalidate()
                let cb = response
                response = nil
                releaseWhenIdle()
                cb?(kind == "done" ? .done(text) : .failed(text))
            case "error": fail(text)
            default: fail("无法识别模型事件。")
            }
        }
    }

    private func releaseWhenIdle() {
        idle?.invalidate()
        idle = Timer.scheduledTimer(withTimeInterval: 90, repeats: false) { [weak self] fired in
            MainActor.assumeIsolated {
                if self?.idle === fired && self?.response == nil { self?.cancel() }
            }
        }
    }

    private func fail(_ text: String) {
        let cb = response
        response = nil
        cancel()
        cb?(.failed(text))
    }

    func cancel() {
        let interrupted = route == .agent ? response : nil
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
        interrupted?(.failed("电脑任务已中断。"))
    }
}
