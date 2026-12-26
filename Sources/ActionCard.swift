import AppKit

@MainActor
enum ActionCard {
    static func jpeg(labels: [String], app: String, voice: Bool = false, frame: Data? = nil) throws -> Data {
        guard (1...32).contains(labels.count) else { throw DeskError("需要 1 至 32 个备选操作。") }
        let image = frame.flatMap { NSBitmapImageRep(data:$0) }
        if frame != nil && image == nil { throw DeskError("所选画面已失效。") }
        let width = labels.count == 1 && image == nil ? 368 : 720
        let card = 56 + 44 * ((labels.count + 1) / 2)
        let height = card + (image == nil ? 0 : 416)
        // Keep short, generated voice menus within one 448 × 448 vision tile.
        let scale = voice && image == nil && width * height > 448 * 448 && labels.count <= 16 ? 0.8 : 1.0
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(Double(width) * scale),
            pixelsHigh: Int(ceil(Double(height) * scale)),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw DeskError("无法绘制备选操作。")
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSRect(origin: .zero, size: bitmap.size).fill()
        context.cgContext.scaleBy(x: scale, y: scale)

        func draw(_ text: String, in rect: NSRect, number: Bool = false) {
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ") as NSString
            let style = NSMutableParagraphStyle()
            style.alignment = number ? .center : .left
            style.lineBreakMode = .byTruncatingTail
            var attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 24, weight: .semibold),
                .foregroundColor: number ? NSColor.white : NSColor.black,
                .paragraphStyle: style
            ]
            let length = line.size(withAttributes: attrs).width
            if length > rect.width {
                attrs[.font] = NSFont.systemFont(ofSize: max(16, floor(24 * rect.width / length)), weight: .semibold)
            }
            let h = ceil(line.size(withAttributes: attrs).height)
            line.draw(in: NSRect(x: rect.minX, y: floor(rect.midY - h / 2), width: rect.width, height: h), withAttributes: attrs)
        }

        if let image {
            let scale = min(704 / CGFloat(image.pixelsWide),400 / CGFloat(image.pixelsHigh))
            let w = CGFloat(image.pixelsWide) * scale
            let h = CGFloat(image.pixelsHigh) * scale
            guard image.draw(in:NSRect(x:(720-w)/2, y:8, width:w, height:h)) else {
                throw DeskError("无法合并所选画面。")
            }
        }
        let header = voice ? "请根据语音只回答操作编号，无法完成答0" : "当前应用 · \(app)"
        draw(header, in: NSRect(x: 16, y: height - 48, width: width - 32, height: 44))
        for (index, label) in labels.enumerated() {
            let x = 12 + index % 2 * 352
            let y = height - 88 - index / 2 * 44
            NSColor(red: 0.04, green: 0.19, blue: 0.29, alpha: 1).setFill()
            let badge = NSRect(x: x, y: y, width: 40, height: 36)
            NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()
            draw(String(index + 1), in: badge, number: true)
            draw(label, in: NSRect(x: x + 50, y: y, width: 290, height: 36))
        }
        guard let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.92]) else {
            throw DeskError("无法生成备选操作图片。")
        }
        return jpeg
    }
}
