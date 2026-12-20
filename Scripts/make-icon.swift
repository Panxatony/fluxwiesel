// Draws the Fluxwiesel app icon: a disk seen as a map of tracks and sectors,
// above the flux signal it is read as. Usage: swift make-icon.swift out.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: space,
        components: [
            CGFloat((hex >> 16) & 0xff) / 255, CGFloat((hex >> 8) & 0xff) / 255, CGFloat(hex & 0xff) / 255, alpha,
        ])!
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
}

// Background: the standard macOS rounded square.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.45))
ctx.addPath(tilePath)
ctx.setFillColor(color(0x101828))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
ctx.drawLinearGradient(
    gradient([color(0x24406b), color(0x0c1424)]),
    start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

// The disk.
let center = CGPoint(x: 512, y: 572)
let outer: CGFloat = 282
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: color(0x000000, 0.6))
ctx.setFillColor(color(0x15181d))
ctx.fillEllipse(in: CGRect(x: center.x - outer, y: center.y - outer, width: outer * 2, height: outer * 2))
ctx.restoreGState()

// Tracks, cut into sectors. Most are good, a few are not.
let rings = 6
let sectors = 18
let bad: [Int: [Int: UInt32]] = [1: [4: 0xffb020], 3: [11: 0xff453a, 12: 0xffb020], 4: [2: 0xffb020]]
let inner: CGFloat = 112
let ringWidth = (outer - 14 - inner) / CGFloat(rings)
for ring in 0..<rings {
    let radius = inner + (CGFloat(ring) + 0.5) * ringWidth
    for sector in 0..<sectors {
        let step = 2 * CGFloat.pi / CGFloat(sectors)
        let gap = 5.5 / radius
        let start = CGFloat.pi / 2 - CGFloat(sector) * step - gap
        let end = start - step + 2 * gap
        let shade = 0.72 + 0.28 * CGFloat(ring) / CGFloat(rings - 1)
        ctx.setStrokeColor(bad[ring]?[sector].map { color($0) } ?? color(0x34d27b, shade))
        ctx.setLineWidth(ringWidth - 7)
        ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
        ctx.strokePath()
    }
}

// Hub.
let hub: CGFloat = 92
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: center.x - hub, y: center.y - hub, width: hub * 2, height: hub * 2))
ctx.clip()
ctx.drawLinearGradient(
    gradient([color(0xf2f4f7), color(0x8b93a1)]),
    start: CGPoint(x: center.x, y: center.y + hub), end: CGPoint(x: center.x, y: center.y - hub), options: [])
ctx.restoreGState()
ctx.setFillColor(color(0x15181d))
ctx.fillEllipse(in: CGRect(x: center.x - 26, y: center.y - 26, width: 52, height: 52))
ctx.fill(CGRect(x: center.x + 40, y: center.y - 14, width: 30, height: 28))

// The flux signal: a square wave with the three interval lengths of MFM.
let cells: [CGFloat] = [2, 3, 2, 4, 2, 2, 3, 4, 3, 2, 2, 4, 3, 2]
let total = cells.reduce(0, +)
let left: CGFloat = 196
let width: CGFloat = 632
let low: CGFloat = 176
let high: CGFloat = 236
let wave = CGMutablePath()
var x = left
var up = false
wave.move(to: CGPoint(x: x, y: low))
for cell in cells {
    x += cell / total * width
    wave.addLine(to: CGPoint(x: x, y: up ? high : low))
    up.toggle()
    if x < left + width - 1 { wave.addLine(to: CGPoint(x: x, y: up ? high : low)) }
}
ctx.setShadow(offset: .zero, blur: 22, color: color(0x5ac8fa, 0.9))
ctx.addPath(wave)
ctx.setStrokeColor(color(0x9be1ff))
ctx.setLineWidth(15)
ctx.setLineJoin(.round)
ctx.setLineCap(.round)
ctx.strokePath()
ctx.restoreGState()

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("Konnte \(url.path) nicht schreiben") }
