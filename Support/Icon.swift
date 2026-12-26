import AppKit
let folder = URL(fileURLWithPath:"build/Desk.iconset")
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
for n in [16,32,128,256,512] {
    for s in [1,2] {
        let px=n*s
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)!
        let ct=NSGraphicsContext.current!.cgContext
        ct.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)
        let body=NSBezierPath(roundedRect:NSRect(x:75,y:75,width:874,height:874),xRadius:194,yRadius:194)
        NSGradient(starting:NSColor(red:0.09,green:0.29,blue:0.3,alpha:1),ending:NSColor(red:0.025,green:0.04,blue:0.11,alpha:1))!.draw(in:body,angle:308)
        let mint=NSColor(red:0.44,green:1,blue:0.79,alpha:1)
        let aquamarine=NSColor(red:0.28,green:0.8,blue:1,alpha:1)
        let path=NSBezierPath()
        path.move(to:.init(x:216,y:308))
        path.curve(to:.init(x:596,y:690),controlPoint1:.init(x:382,y:615),controlPoint2:.init(x:460,y:916))
        path.line(to:.init(x:800,y:308))
        path.lineWidth=91
        path.lineCapStyle = .round
        mint.setStroke()
        path.stroke()
        let wave=NSBezierPath()
        wave.move(to:.init(x:415,y:331))
        wave.curve(to:.init(x:794,y:548),controlPoint1:.init(x:573,y:332),controlPoint2:.init(x:726,y:428))
        wave.lineWidth=83; wave.lineCapStyle = .round
        aquamarine.setStroke(); wave.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(n)x\(n)" + (s==2 ? "@2x" : "") + ".png"
        try rep.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name))
    }
}
