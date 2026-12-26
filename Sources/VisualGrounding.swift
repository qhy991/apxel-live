import AppKit
import Vision

/// Numbers beyond the AX list are local visual anchors on this one capture.
struct VisualGrounding {
    let jpeg: Data
    let labels: [String]
    private let controls: Int
    private var points = [ComputerTarget]()

    init(jpeg: Data, labels: [String]) throws {
        guard let bitmap = NSBitmapImageRep(data:jpeg), let image = bitmap.cgImage else {
            throw DeskError("无法读取窗口画面。")
        }
        let width = image.width, height = image.height
        let w = CGFloat(width), h = CGFloat(height)
        let text = VNRecognizeTextRequest()
        text.recognitionLanguages = ["zh-Hans", "en-US"]
        text.usesLanguageCorrection = false
        let outlines = VNDetectContoursRequest()
        outlines.maximumImageDimension = max(width,height)
        try VNImageRequestHandler(cgImage:image).perform([text,outlines])
        var count = 0
        let names = Array(labels.prefix { label in
            count += min(45,label.count) + 5
            return count < 580
        })
        controls = names.count
        var rects = [(CGRect,String)]()
        func add(_ region: CGRect, _ label: String) {
            let box = region.applying(CGAffineTransform(scaleX:w,y:h))
            guard box.width >= 12, box.height >= 10, box.width < 0.87*w, box.height < 0.40*h,
                  !rects.contains(where:{ $0.0.contains(CGPoint(x:box.midX,y:box.midY)) ||
                      hypot($0.0.midX-box.midX,$0.0.midY-box.midY) < 22 }) else { return }
            rects.append((box,label))
        }
        for line in text.results ?? [] {
            guard let word = line.topCandidates(1).first?.string, word.count <= 24,
                  !names.contains(where:{ $0.contains(word) }) else { continue }
            add(line.boundingBox,word)
            if rects.count >= 12 { break }
        }
        if let result = outlines.results?.first {
            for i in 0..<min(400,result.contourCount) {
                if rects.count >= 20 { break }
                let bounds = try result.contour(at:i).normalizedPath.boundingBox
                let ratio = bounds.width*w / max(1,bounds.height*h)
                guard (0.55...2.0).contains(ratio), bounds.width*w >= 18, bounds.height*h >= 18 else { continue }
                add(bounds,"图标")
            }
        }
        if rects.isEmpty {
            self.jpeg = jpeg
            self.labels = names
            return
        }
        guard let canvas = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,bitsPerSample:8,
              samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let context = NSGraphicsContext(bitmapImageRep:canvas) else { throw DeskError("无法绘制目标标记。") }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        var all = names
        for (rect,name) in rects {
            let target = ComputerTarget.point(Int((1000*rect.midX/w).rounded()),Int((1000-1000*rect.midY/h).rounded()))
            points.append(target)
            all.append("图中 \(name)")
            let tag = String(all.count) as NSString
            let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.boldSystemFont(ofSize:w > 650 ? 16 : 13),.foregroundColor:NSColor.white]
            let size = tag.size(withAttributes:attrs)
            let badge = CGRect(x:max(0, min(w-size.width-6,rect.minX-3)), y:max(0,min(h-size.height-2,rect.maxY-4)),
                              width:size.width+6,height:size.height+2)
            NSColor.black.setFill()
            badge.fill()
            tag.draw(at:CGPoint(x:badge.minX+3,y:badge.minY+1),withAttributes:attrs)
        }
        self.labels = all
        guard let data = canvas.representation(using:.jpeg,properties:[.compressionFactor:0.88]) else {
            throw DeskError("无法生成操作画面。")
        }
        self.jpeg = data
    }

    func resolve(_ action: ComputerAction) -> ComputerAction {
        func point(_ target: ComputerTarget) -> ComputerTarget {
            guard case .id(let n) = target, n > controls, n <= labels.count else { return target }
            return points[n-controls-1]
        }
        switch action {
        case .click(let t): return .click(point(t))
        case .doubleClick(let t): return .doubleClick(point(t))
        case .hover(let t): return .hover(point(t))
        case .drag(let a,let b): return .drag(point(a),point(b))
        case .scroll(let t,let n): return .scroll(point(t),n)
        default: return action
        }
    }
}
