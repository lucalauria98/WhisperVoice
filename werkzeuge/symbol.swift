// Zeichnet das App-Symbol (Wellenform auf blauer Kachel) in einen .iconset-Ordner.
// Aufruf: swift werkzeuge/symbol.swift <ziel.iconset>   — danach: iconutil -c icns <ziel.iconset>

import AppKit

let ziel = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: ziel, withIntermediateDirectories: true)

let groessen: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

func zeichne(_ px: Int) -> Data {
    let bild = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bild)

    let s = CGFloat(px)
    let rand = s * 100 / 1024                       // macOS-Raster: 824er Kachel in 1024
    let kachel = NSRect(x: rand, y: rand, width: s - 2 * rand, height: s - 2 * rand)
    let form = NSBezierPath(roundedRect: kachel, xRadius: kachel.width * 0.225, yRadius: kachel.width * 0.225)

    let schatten = NSShadow()
    schatten.shadowColor = NSColor.black.withAlphaComponent(0.25)
    schatten.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    schatten.shadowBlurRadius = s * 0.02
    NSGraphicsContext.saveGraphicsState()
    schatten.set()
    NSColor.black.setFill()
    form.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(
        starting: NSColor(srgbRed: 0.38, green: 0.47, blue: 1.00, alpha: 1),
        ending: NSColor(srgbRed: 0.24, green: 0.20, blue: 0.74, alpha: 1)
    )!.draw(in: form, angle: -90)

    let hoehen: [CGFloat] = [0.20, 0.42, 0.66, 0.36, 0.82, 0.52, 0.30, 0.58, 0.22]
    let breiteGesamt = kachel.width * 0.62
    let balken = breiteGesamt / CGFloat(hoehen.count * 2 - 1)
    var x = kachel.midX - breiteGesamt / 2
    NSColor.white.setFill()
    for h in hoehen {
        let hoehe = max(balken, kachel.height * 0.6 * h)
        let r = NSRect(x: x, y: kachel.midY - hoehe / 2, width: balken, height: hoehe)
        NSBezierPath(roundedRect: r, xRadius: balken / 2, yRadius: balken / 2).fill()
        x += balken * 2
    }

    NSGraphicsContext.restoreGraphicsState()
    return bild.representation(using: .png, properties: [:])!
}

for (name, px) in groessen {
    try zeichne(px).write(to: ziel.appendingPathComponent(name + ".png"))
}
