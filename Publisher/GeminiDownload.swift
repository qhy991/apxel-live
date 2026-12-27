import Foundation

struct GeminiDownload {
    private let folder: URL
    private let stem: String
    private let source: URL
    private let existing: Set<String>

    init(folder: URL, stem: String, source: URL) throws {
        guard source.scheme == "https", source.host == "contribution.usercontent.google.com",
              source.port == nil, source.user == nil, source.password == nil,
              !stem.isEmpty, !stem.hasPrefix("."), !stem.contains("/"),
              stem.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw DeskError("Gemini 附件名称或下载来源不符合要求。")
        }
        self.folder = folder
        self.stem = stem
        self.source = source
        existing = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path).map {
            $0.hasSuffix(".crdownload") ? String($0.dropLast(".crdownload".count)) : $0
        })
    }

    func completed() throws -> URL? {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let matches = files.filter { file in
            guard file.pathExtension.lowercased() == "zip", !existing.contains(file.lastPathComponent) else { return false }
            let name = file.deletingPathExtension().lastPathComponent
            return name == stem || (name.hasPrefix(stem) && name.dropFirst(stem.count).wholeMatch(of: #/ \([1-9][0-9]*\)/#) != nil)
        }
        guard matches.count <= 1 else { throw DeskError("出现多个同名 ZIP，无法确认本次下载。") }
        guard let file = matches.first else { return nil }
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink == false else {
            throw DeskError("Gemini 下载结果不是普通文件。")
        }
        guard let size = info.fileSize, size > 0 else { return nil }
        var bytes = Data(count: 65536)
        let count = bytes.withUnsafeMutableBytes {
            getxattr(file.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        }
        if count < 0 && (errno == ENOATTR || errno == ENOENT) { return nil }
        guard count > 0,
              let origins = try? PropertyListSerialization.propertyList(from: bytes.prefix(count), format: nil) as? [String],
              origins.first == source.absoluteString else {
            throw DeskError("ZIP 来源与本次 Gemini 附件不符，已停止。")
        }
        return file
    }
}
