import AVFoundation

@main struct NativeSoundChecks {
    static func samples(_ rate: Int, _ channels: AVAudioChannelCount) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:channels)!
        let input = try NativePCM(input:format)
        let chunkSizes = [2048,513,887,rate,1729]
        var offset = 0
        var chunks = 0
        var received = 0
        while offset < 2*rate {
            let count = min(chunkSizes[chunks % chunkSizes.count], 2*rate-offset)
            let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count))!
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<count {
                for channel in 0..<Int(channels) {
                    buffer.floatChannelData![channel][i] = offset+i < rate ? 0.5 : -0.25
                }
            }
            chunks += 1
            offset += count
            if let frame = try input.append(buffer) {
                guard frame.count == 32000 else { throw DeskError("Wrong frame size \(frame.count)") }
                let expected = received == 0 ? 16384 : -8192
                let valid = frame.withUnsafeBytes { bytes in
                    (128..<15872).allSatisfy { i in
                        let value = bytes.loadUnaligned(fromByteOffset:i * 2,as:Int16.self)
                        return abs(Int(value) - expected) <= 5
                    }
                }
                guard valid else { throw DeskError("Signal discontinuity at \(rate) Hz in frame \(received)") }
                received += 1
            }
        }
        guard received == 2 else { throw DeskError("Rate \(rate) produced \(received) frames for 2 s") }
        let other = AVAudioFormat(standardFormatWithSampleRate:8_000,channels:1)!
        let invalid = AVAudioPCMBuffer(pcmFormat:other,frameCapacity:10)!
        invalid.frameLength = invalid.frameCapacity
        do {
            _ = try input.append(invalid)
            fatalError("Accepted input format change")
        } catch is DeskError {}
    }

    @MainActor static func main() throws {
        try samples(16_000,1)
        try samples(44_100,2)
        try samples(48_000,1)
        let format = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
        let stream = try NativePCM(input:format)
        let block = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:640)!
        block.frameLength = 640
        for (index, sample) in [0.1,0,0.1,0.1,0.1].enumerated() {
            for i in 0..<640 { block.floatChannelData![0][i] = Float(sample) }
            let frame = try stream.append(block)
            precondition(frame == nil && stream.voiceStarted == (index == 3))
        }
        let pcm = Data([0,128,0,0,0,64,255,127])
        let output = try NativePCM.playback(pcm)
        let values = output.floatChannelData![0]
        precondition(output.format.sampleRate == 24_000 && output.format.channelCount == 1 && output.frameLength == 4)
        precondition(values[0] == -1 && values[1] == 0 && values[2] == 0.5 && values[3] == 32767.0/32768)
        precondition((try? NativePCM.playback(Data([0]))) == nil)
        precondition((try? NativePCM.playback(Data(count:384002))) == nil)
        let sound = NativeSound()
        sound.interrupt()
        sound.stop()
        sound.stop()
        precondition(!sound.playing && (try? sound.play(pcm)) == nil)
        print("PASS native PCM, 16/44.1/48 kHz, irregular chunks, format change rejection, signed 24 kHz playback samples, stopped output")
    }
}
