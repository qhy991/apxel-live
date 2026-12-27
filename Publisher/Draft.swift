import Foundation
import CryptoKit
import ImageIO

struct Draft: Codable {
    var title: String
    let images: [String]
    let archive,sourceDigest,body:String
    var topics:[String] {
        let all = body.components(separatedBy:.whitespacesAndNewlines).filter{!$0.isEmpty}
        return Array(all.reversed().prefix(while: { $0.hasPrefix("#") && $0.count > 1 }).reversed())
    }
    var text:String {
        var s = body
        for tag in topics.reversed() {
            s = s.trimmingCharacters(in:.whitespacesAndNewlines)
            s.removeLast(tag.count)
        }
        return s.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    var dir:URL { URL(fileURLWithPath:images[0]).deletingLastPathComponent() }
    static func normalized(_ s:String)->String {
        s.replacingOccurrences(of:"[话题]#", with:"").filter{!$0.isWhitespace && $0 != "\u{200b}" && $0 != "\u{feff}" && $0 != "\u{2060}"}
    }
    func validate(_ job:URL) throws -> String {
        let length = body.utf16.count, limit = 1000
        guard length <= limit else {
            throw DeskError("正文含话题共 \(length) 个 UTF-16 单元，上限为 \(limit)。请精简 ZIP 中的文案。")
        }
        guard (1...18).contains(images.count), !text.isEmpty,
              !body.contains("[话题]#"), topics.count <= 10, Set(topics).count == topics.count,
              sourceDigest.range(of:"^[a-f0-9]{64}$",options:.regularExpression) != nil else {
            throw DeskError("包内文案、话题或卡片数量不符合发布规格。")
        }
        guard dir.path == job.appendingPathComponent("images").path,
              try FileManager.default.contentsOfDirectory(atPath:dir.path).sorted() == images.map({URL(fileURLWithPath:$0).lastPathComponent})
        else { throw DeskError("解压目录和任务清单不匹配。") }
        var hash = SHA256()
        hash.update(data:Data((title+"\n"+body+"\n"+sourceDigest).utf8))
        for (i,path) in images.enumerated() {
            let u = URL(fileURLWithPath:path)
            guard u.deletingLastPathComponent() == dir, u.deletingPathExtension().lastPathComponent == String(format:"card_%02d",i+1),
                  ["jpg","png"].contains(u.pathExtension), u.resolvingSymlinksInPath().path == u.path else {
                throw DeskError("卡片顺序或路径无效。")
            }
            let d = try Data(contentsOf:u)
            guard let source = CGImageSourceCreateWithData(d as CFData,nil),
                  CGImageSourceGetCount(source)==1,
                  CGImageSourceGetStatus(source) == .statusComplete,
                  let dim = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                  let w=dim[kCGImagePropertyPixelWidth] as? Int, let h=dim[kCGImagePropertyPixelHeight] as? Int,
                  (1...16000).contains(w), (1...16000).contains(h),
                  CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:64] as CFDictionary) != nil
            else { throw DeskError("无法解码第 \(i+1) 张卡片。") }
            hash.update(data:d)
        }
        return hash.finalize().map {String(format:"%02x",$0)}.joined()
    }
}

struct Appointment {
    let time: PublicationTime
    let infra: Bool
    static let group = "Agent4Infra"
}

struct PublishJob {
    let folder:URL
    let draft:Draft
    let fingerprint:String
    let account:String
    var marker:URL { folder.deletingLastPathComponent().appendingPathComponent(draft.sourceDigest+".submitted") }
    var receipt:URL { folder.appendingPathComponent("receipt.json") }
    static func load(_ folder: URL, account: String) throws -> PublishJob {
        let draft = try JSONDecoder().decode(Draft.self, from: Data(contentsOf: folder.appendingPathComponent("draft.json")))
        let pin = try String(contentsOf: folder.appendingPathComponent("draft.sha256"), encoding: .utf8)
        let job = PublishJob(folder:folder, draft:draft, fingerprint:pin, account:account)
        try job.verify()
        return job
    }
    func verify() throws {
        guard try draft.validate(folder) == fingerprint, !draft.title.isEmpty, draft.title.utf16.count <= 20 else {
            throw DeskError("任务内容发生变化，停止发布。")
        }
    }
    func save(_ state:String, _ plan:Appointment? = nil, at date: Date = Date()) throws {
        var record:[String:Any] = ["archive":draft.archive, "sourceDigest":draft.sourceDigest, "account":account,
            "title":draft.title, "images":draft.images.count, "topics":draft.topics.count, "time":ISO8601DateFormatter().string(from:date),"state":state]
        if let plan {
            if case .scheduled(let slot) = plan.time { record["scheduledFor"] = slot }
            record["infra"] = plan.infra
            if plan.infra { record["requestedGroup"] = Appointment.group }
        }
        try JSONSerialization.data(withJSONObject:record,options:[.prettyPrinted,.sortedKeys]).write(to:receipt,options:.atomic)
        logStep("STATE \(state) cards=\(draft.images.count) body=\(draft.body.count) topics=\(draft.topics.count)")
    }
}
