import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let foregroundOnly = CommandLine.arguments.contains("--foreground")
let menuOnly = CommandLine.arguments.contains("--menu")
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func arc(center: NSPoint, radius: CGFloat, from start: CGFloat, to end: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: end)
    path.lineCapStyle = .round
    return path
}

func disc(x: CGFloat, y: CGFloat, diameter: CGFloat, start: NSColor, end: NSColor, template: Bool) {
    let path = NSBezierPath(ovalIn: NSRect(x: x, y: y, width: diameter, height: diameter))
    if template {
        start.setFill()
        path.fill()
    } else {
        NSGradient(starting: start, ending: end)?.draw(in: path, angle: -49)
    }
}

func drawOrbit(dark: Bool, template: Bool) {
    let ink = template ? NSColor.black : color(dark ? 0xf6ebd6 : 0x2a292e)
    let arcCenter = NSPoint(x: 64, y: 64)
    ink.setStroke()
    for path in [arc(center: arcCenter, radius: 34, from: 55, to: 238),
                 arc(center: arcCenter, radius: 34, from: 269, to: 400)] {
        path.lineWidth = template ? 7.5 : 6
        path.stroke()
    }
    disc(x: 62, y: 56, diameter: 23,
         start: template ? ink : color(dark ? 0xff8865 : 0xe26749),
         end: color(dark ? 0xd95136 : 0xb13424), template: template)
    disc(x: 81, y: 87, diameter: 17,
         start: template ? ink : color(dark ? 0x92bedf : 0x5c88b1),
         end: color(dark ? 0x5388b6 : 0x345984), template: template)
    disc(x: 37, y: 24, diameter: 15, start: ink, end: ink, template: template)
}

func render(size: Int, dark: Bool, template: Bool, stopped: Bool = false) throws -> Data {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw CocoaError(.fileWriteUnknown)
    }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    let scale = CGFloat(size) / 128
    context.cgContext.scaleBy(x: scale, y: scale)
    if template {
        context.cgContext.saveGState()
        context.cgContext.translateBy(x: -23, y: -23)
        context.cgContext.scaleBy(x: 1.36, y: 1.36)
    } else if !foregroundOnly {
        let tile = NSBezierPath(roundedRect: NSRect(x: 7, y: 7, width: 114, height: 114),
                                xRadius: 28, yRadius: 28)
        NSGradient(starting: color(dark ? 0x32394b : 0xfff8ea),
                   ending: color(dark ? 0x1b2029 : 0xe7d9c4))?.draw(in: tile, angle: -49)
    }
    drawOrbit(dark: dark, template: template)
    if template { context.cgContext.restoreGState() }
    if stopped {
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: 17, y: 111))
        slash.line(to: NSPoint(x: 111, y: 17))
        slash.lineCapStyle = .round
        context.cgContext.saveGState()
        context.cgContext.setBlendMode(.clear)
        slash.lineWidth = 22
        slash.stroke()
        context.cgContext.restoreGState()
        NSColor.black.setStroke()
        slash.lineWidth = 10
        slash.stroke()
    }
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png
}

if menuOnly {
    for scale in [1, 2] {
        try render(size: 18 * scale, dark: false, template: true)
            .write(to: destination.appendingPathComponent("VorkursStatus@\(scale)x.png"))
        try render(size: 18 * scale, dark: false, template: true, stopped: true)
            .write(to: destination.appendingPathComponent("VorkursStatusStopped@\(scale)x.png"))
    }
} else {
    for dark in [false, true] {
        for size in [16, 32, 64, 128, 256, 512, 1024] {
            let filename = "Vorkurs-\(dark ? "dark" : "light")-\(size).png"
            try render(size: size, dark: dark, template: false)
                .write(to: destination.appendingPathComponent(filename))
        }
    }
}
