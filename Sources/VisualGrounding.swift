import AppKit
import Vision

struct VisualGrounding {
    let jpeg: Data
    let labels: [String]
    let recognizedText: String
    private let axControlCount: Int
    private var points = [ComputerTarget]()
    private var compactTargets: ClosedRange<Int>?

    init(jpeg: Data, labels: [String], goal: String?, checkingResult: Bool) throws {
        guard let bitmap = NSBitmapImageRep(data:jpeg), let image = bitmap.cgImage else {
            throw DeskError("无法读取窗口画面。")
        }
        let width = image.width, height = image.height
        let source = CGSize(width:width,height:height)
        let text = VNRecognizeTextRequest()
        text.recognitionLanguages = ["zh-Hans", "en-US"]
        text.usesLanguageCorrection = checkingResult
        let outlines = VNDetectContoursRequest()
        outlines.maximumImageDimension = max(width,height)
        try VNImageRequestHandler(cgImage:image).perform([text,outlines])
        let lines = (text.results ?? []).compactMap { item in
            item.topCandidates(1).first.map { (item.boundingBox,$0.string) }
        }
        recognizedText = lines.map(\.1).joined(separator:"\n")
        var count = 0
        let names = Array(labels.prefix { label in
            count += min(45,label.count) + 5
            return count < 580
        })
        axControlCount = names.count
        var rects = [(CGRect,String)]()
        func add(_ region: CGRect, _ label: String) {
            let box = region.applying(CGAffineTransform(scaleX:source.width,y:source.height))
            guard box.width >= 12, box.height >= 10, box.width < 0.87*source.width, box.height < 0.40*source.height,
                  !rects.contains(where:{ $0.0.contains(CGPoint(x:box.midX,y:box.midY)) ||
                      hypot($0.0.midX-box.midX,$0.0.midY-box.midY) < 22 }) else { return }
            rects.append((box,label))
        }
        for (bounds,word) in lines {
            guard word.count <= 24,
                  !names.contains(where:{ $0.contains(word) }) else { continue }
            add(bounds,word)
            if rects.count >= 12 { break }
        }
        if let result = outlines.results?.first {
            for i in 0..<min(400,result.contourCount) {
                if rects.count >= 20 { break }
                let bounds = try result.contour(at:i).normalizedPath.boundingBox
                let ratio = bounds.width*source.width / max(1,bounds.height*source.height)
                guard (0.55...2.0).contains(ratio), bounds.width*source.width >= 18, bounds.height*source.height >= 18 else { continue }
                add(bounds,"图标")
            }
        }
        let scale = min(1,448 / sqrt(source.width * source.height))
        let named = names.indices.filter { i in
            guard let goal, names[i].hasPrefix("按钮 ") else { return false }
            let name = String(names[i].dropFirst(3))
            if goal.contains("「" + name + "」") { return true }
            if case .press(let button) = Intent.parse(goal) { return button == name }
            return false
        }
        let simpleControls = names.count == labels.count && names.count <= 12 && named.count == 1 &&
            lines.allSatisfy { line in names.contains(where:{ $0.contains(line.1) }) }
        let largeIcons = labels.isEmpty && lines.isEmpty && (1...6).contains(rects.count) &&
            rects.allSatisfy { min($0.0.width,$0.0.height)*scale >= 36 }
        let compact = goal != nil && scale < 1 && (simpleControls || largeIcons)
        if compact {
            if let i = named.first { compactTargets = (i+1)...(i+1) }
            else { compactTargets = 1...rects.count }
        }
        if rects.isEmpty && !compact {
            self.jpeg = jpeg
            self.labels = names
            return
        }
        let w = compact ? floor(source.width * scale) : source.width
        let h = compact ? floor(source.height * scale) : source.height
        guard let canvas = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(w),pixelsHigh:Int(h),bitsPerSample:8,
              samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let context = NSGraphicsContext(bitmapImageRep:canvas) else { throw DeskError("无法绘制目标标记。") }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        var all = names
        let resize = CGAffineTransform(scaleX:w/source.width,y:h/source.height)
        for (original,name) in rects {
            let rect = original.applying(resize)
            let target = ComputerTarget.point(Int((1000*original.midX/source.width).rounded()),Int((1000-1000*original.midY/source.height).rounded()))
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

    func resolve(_ action: ComputerAction) -> ComputerAction? {
        if let compactTargets {
            guard case .click(.id(let id)) = action, compactTargets.contains(id) else { return nil }
        }
        func point(_ target: ComputerTarget) -> ComputerTarget {
            guard case .id(let n) = target, n > axControlCount, n <= labels.count else { return target }
            return points[n-axControlCount-1]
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
