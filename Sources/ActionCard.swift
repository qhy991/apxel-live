import AppKit

@MainActor
enum ActionCard {
    static func jpeg(labels: [String], app: String) throws -> Data {
        guard (1...32).contains(labels.count) else { throw DeskError("需要 1 至 32 个备选操作。") }
        let width = labels.count == 1 ? 368 : 720
        let height = 56 + 44 * ((labels.count + 1) / 2)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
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

        draw("当前应用 · \(app)", in: NSRect(x: 16, y: height - 48, width: width - 32, height: 44))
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
