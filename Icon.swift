import AppKit
let dir = ".build/Kotoba.iconset"
try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in 1...2 {
        let n = size*scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let box = NSBezierPath(roundedRect:NSRect(x:96,y:96,width:832,height:832),xRadius:190,yRadius:190)
        NSGradient(starting:NSColor(srgbRed:0.025,green:0.085,blue:0.16,alpha:1),ending:NSColor(srgbRed:0.08,green:0.28,blue:0.36,alpha:1))!.draw(in:box,angle:70)
        for (i,h) in [144,302,494,226,380,182].enumerated() {
            NSColor(srgbRed:0.24+CGFloat(i)*0.08,green:0.91,blue:0.76+CGFloat(i)*0.04,alpha:1).setFill()
            NSBezierPath(roundedRect:NSRect(x:226+i*100,y:512-h/2,width:72,height:h),xRadius:36,yRadius:36).fill()
        }
        NSGraphicsContext.current = nil
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"\(dir)/icon_\(size)x\(size)\(suffix).png"))
    }
}
