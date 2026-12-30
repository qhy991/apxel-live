import Foundation

@main struct NativeDuplexChecks {
    static func main() throws {
        func packet(_ fields: [String:Any], _ payload: Data = Data()) throws -> Data {
            let json = try JSONSerialization.data(withJSONObject:fields)
            let head = withUnsafeBytes(of: UInt32(json.count).littleEndian) { Data($0) }
            return head + json + payload
        }
        func read(_ data: Data, _ request: DuplexReply.Request) throws -> DuplexReply {
            let pipe = Pipe()
            try pipe.fileHandleForWriting.write(contentsOf:data)
            try pipe.fileHandleForWriting.close()
            return try DuplexReply.read(pipe.fileHandleForReading,for:request)
        }
        let ready = try packet(["event":"ready","model":"MiniCPM-o-5_5-Q4_K_M.gguf","input":16000,"output":24000,"samples":0])
        _ = try read(ready,.start)
        let bytes = Data([1,0,0,128])
        let reply = try packet(["event":"speak","seq":1,"ms":333,"text":"你好","samples":2,"final":false],bytes)
        let spoken = try read(reply,.frame(1))
        precondition(spoken.header.text == "你好" && spoken.pcm == bytes)
        let cut = try packet(["event":"cut","seq":1,"samples":0])
        _ = try read(cut,.cut(1))
        let invalid: [(Data,DuplexReply.Request)] = [
            (Data([1,0,0]),.start),(Data([255,255,255,255]),.frame(1)),(ready,.frame(1)),
            (try packet(["event":"busy","samples":0]),.start),(reply.dropLast(),.frame(1)),
            (try packet(["event":"speak","seq":1,"ms":1,"samples":-1]),.frame(1)),
            (reply,.frame(2)),(cut,.cut(2)),(reply,.cut(1)),(try packet(["event":"reset","seq":1,"samples":0]),.cut(1))
        ]
        for (data,request) in invalid { precondition((try? read(data,request)) == nil) }
        var input = DuplexInput()
        let silence = Data(count:32000), voice = Data(repeating:0x40,count:32000)
        precondition(DuplexInput.level(voice) > 0.4 && DuplexInput.level(silence) == 0)
        for _ in 0..<40 { try input.append(silence,quiet:true) }
        try input.append(voice,quiet:false)
        try input.append(silence,quiet:true)
        precondition(input.count == 3 && input.next() == silence && input.next() == voice && input.next() == silence)
        for _ in 0..<8 { try input.append(voice,quiet:false) }
        do {
            try input.append(voice,quiet:false)
            preconditionFailure("unbounded capture")
        } catch is DeskError {}
        print("PASS native packet framing, sample alignment, sequence, cut acknowledgement, bounded audio queue")
    }
}
