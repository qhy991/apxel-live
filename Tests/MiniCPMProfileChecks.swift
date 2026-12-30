import Foundation

@main
struct MiniCPMProfileChecks {
    static func main() throws {
        let old = MiniCPMProfile.v45, new = MiniCPMProfile.v55
        let models = ["MiniCPM-o-4_5-Q4_K_M.gguf", "MiniCPM-o-5_5-Q4_K_M.gguf"]
        let backends = ["apxinf-metal", "llama.cpp-omni"]
        let selectors = ["apxinf-mlx", "greedy"]
        let layers = [36, 40]
        for (index, profile) in [old, new].enumerated() {
            for bits in 0..<16 {
                let match = profile.matches(model: models[bits & 1], backend: backends[(bits >> 1) & 1],
                                            selector: selectors[(bits >> 2) & 1], layers: layers[bits >> 3])
                guard match == (bits == index * 15) else { throw DeskError("Mixed model receipt \(bits)") }
            }
            let env = profile.environment(streaming: true)
            guard env["APXEL_MINICPM"] == profile.rawValue,
                  env["APXEL_STREAM_LAYERS"] == (profile == old ? "1" : nil),
                  profile.environment(streaming: false)["APXEL_STREAM_LAYERS"] == nil else {
                throw DeskError("Inherited worker configuration")
            }
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let weights = root.appendingPathComponent("Models/MiniCPM-o-5_5-gguf")
        try fm.createDirectory(at: weights, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let executable = root.appendingPathComponent("ApxelDesk")
        func refuse(_ reason: String) throws {
            do { try new.requireReady(home: root, executable: executable) }
            catch let error as DeskError where error.localizedDescription.contains(reason) { return }
            throw DeskError("Expected unavailable component \(reason)")
        }
        try old.requireReady(home: root, executable: executable)
        try refuse("desk-omni55")
        try fm.createSymbolicLink(at: root.appendingPathComponent("desk-omni55"),
                                  withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
        try refuse(models[1])
        try Data("GGUF".utf8).write(to: weights.appendingPathComponent(models[1]))
        try refuse(models[1])
        print("PASS profile receipts, worker configuration and missing/incomplete 5.5 files")
    }
}
