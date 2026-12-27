import Foundation

@main struct GeminiDownloadChecks {
    static func main() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let source = URL(string: "https://contribution.usercontent.google.com/download/item?part=1")!
        func file(_ name: String, origins: [String] = []) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try Data("fixture".utf8).write(to: url)
            if !origins.isEmpty {
                let bytes = try PropertyListSerialization.data(fromPropertyList: origins, format: .binary, options: 0)
                let rc = bytes.withUnsafeBytes {
                    setxattr(url.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
                }
                precondition(rc == 0)
            }
            return url
        }
        func rejected(_ check: () throws -> Void) throws {
            do { try check() } catch is DeskError { return }
            preconditionFailure("Expected rejection")
        }
        func start(_ stem: String) throws -> GeminiDownload {
            try GeminiDownload(folder: folder, stem: stem, source: source)
        }
        try rejected {
            _ = try GeminiDownload(folder: folder, stem: "cards", source: URL(string: "https://example.com/")!)
        }
        let old = try file("cards.zip", origins: [source.absoluteString])
        let partial = try file("cards (1).zip.crdownload", origins: [source.absoluteString])
        let download = try start("cards")
        try fm.moveItem(at: partial, to: folder.appendingPathComponent("cards (1).zip"))
        _ = try file("cards_other.zip", origins: [source.absoluteString])
        _ = try file("cards (2).zip.crdownload")
        let pending = try download.completed()
        precondition(pending == nil)
        let expected = try file("cards (3).ZIP", origins: [source.absoluteString])
        let result = try download.completed()
        precondition(result?.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path)
        _ = try file("cards (4).zip", origins: [source.absoluteString])
        try rejected { _ = try download.completed() }
        let link = try start("link")
        try fm.createSymbolicLink(at: folder.appendingPathComponent("link.zip"), withDestinationURL: old)
        try rejected { _ = try link.completed() }
        let wrong = try start("wrong")
        _ = try file("wrong.zip", origins: [source.absoluteString + "2", source.absoluteString])
        try rejected { _ = try wrong.completed() }
        let fresh = try start("fresh")
        _ = try file("fresh.zip")
        let unknown = try fresh.completed()
        precondition(unknown == nil)
        let correct = try file("fresh.zip", origins: [source.absoluteString])
        let ready = try fresh.completed()
        precondition(ready?.resolvingSymlinksInPath().path == correct.resolvingSymlinksInPath().path)
        print("Gemini download checks passed")
    }
}
