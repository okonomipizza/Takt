// Two overlapping glass reading panes, with the larger pane behind.
import AppKit

func render(_ size: Int, to url: URL) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphics
    let ctx = graphics.cgContext
    let scale = CGFloat(size) / 1024
    ctx.scaleBy(x: scale, y: scale)
    func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16)/255, green: CGFloat(rgb >> 8 & 255)/255,
                blue: CGFloat(rgb & 255)/255, alpha: alpha)
    }
    func tile(_ rect: CGRect, _ radius: CGFloat, _ colors: [NSColor], _ angle: CGFloat, _ rim: CGFloat) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        NSGradient(colors: colors)!.draw(in: path, angle: angle)
        color(0xffffff, rim).setStroke()
        path.lineWidth = 5
        path.stroke()
    }
    let base = CGRect(x: 100,y: 100,width: 824,height: 824)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0,height: -12*scale), blur: 22*scale, color: color(0x090b25,0.4).cgColor)
    color(0x22265d).setFill()
    NSBezierPath(roundedRect: base,xRadius: 185,yRadius: 185).fill()
    ctx.restoreGState()
    tile(base,185,[color(0x626bff),color(0x2936a5),color(0x101641)],-62,0.32)
    func pane(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, angle: CGFloat, colors: [NSColor]) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: angle)
        let rect = CGRect(x: -width/2, y: -height/2, width: width, height: height)
        tile(rect, 70, colors, 62, 0.65)
        ctx.restoreGState()
    }
    pane(x: 416, y: 548, width: 392, height: 528, angle: 0.19,
         colors: [color(0x1555ff), color(0x39bfff), color(0xd4ffff)])
    pane(x: 640, y: 465, width: 326, height: 440, angle: -0.19,
         colors: [color(0x6a46ff, 0.86), color(0xb58aff, 0.55), color(0xffedff, 0.95)])
    try bitmap.representation(using:.png,properties:[:])!.write(to:url)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16,32,128,256,512] {
    for density in [1,2] {
        let name = "icon_\(points)x\(points)" + (density == 2 ? "@2x" : "") + ".png"
        try render(points*density,to:folder.appendingPathComponent(name))
    }
}
