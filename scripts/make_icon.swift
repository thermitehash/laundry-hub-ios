// Draws the app icon: a washer door with a garment tag on Linen & Teal.
// Usage: swift scripts/make_icon.swift App/Assets.xcassets/AppIcon.appiconset
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func draw(dark: Bool, to url: URL) {
    let s: CGFloat = 1024
    let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let top = dark ? CGColor(red: 0.07, green: 0.09, blue: 0.10, alpha: 1) : CGColor(red: 0.16, green: 0.50, blue: 0.62, alpha: 1)
    let bottom = dark ? CGColor(red: 0.10, green: 0.16, blue: 0.19, alpha: 1) : CGColor(red: 0.12, green: 0.44, blue: 0.55, alpha: 1)
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top, bottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])
    let ink = dark ? CGColor(red: 0.42, green: 0.64, blue: 0.72, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    let linen = CGColor(red: 0.95, green: 0.97, blue: 0.97, alpha: dark ? 0.12 : 0.22)
    // Door ring
    ctx.setStrokeColor(ink)
    ctx.setLineWidth(56)
    ctx.strokeEllipse(in: CGRect(x: 212, y: 212, width: 600, height: 600))
    // Water
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: 262, y: 262, width: 500, height: 500))
    ctx.clip()
    ctx.setFillColor(linen)
    let wave = CGMutablePath()
    wave.move(to: CGPoint(x: 200, y: 470))
    wave.addCurve(to: CGPoint(x: 512, y: 470), control1: CGPoint(x: 300, y: 560), control2: CGPoint(x: 412, y: 380))
    wave.addCurve(to: CGPoint(x: 830, y: 470), control1: CGPoint(x: 612, y: 560), control2: CGPoint(x: 730, y: 380))
    wave.addLine(to: CGPoint(x: 830, y: 200))
    wave.addLine(to: CGPoint(x: 200, y: 200))
    wave.closeSubpath()
    ctx.addPath(wave)
    ctx.fillPath()
    ctx.restoreGState()
    // Tag
    ctx.saveGState()
    ctx.translateBy(x: 560, y: 600)
    ctx.rotate(by: -0.45)
    let tag = CGMutablePath()
    tag.move(to: CGPoint(x: 0, y: 0))
    tag.addLine(to: CGPoint(x: 150, y: 0))
    tag.addLine(to: CGPoint(x: 230, y: 75))
    tag.addLine(to: CGPoint(x: 150, y: 150))
    tag.addLine(to: CGPoint(x: 0, y: 150))
    tag.closeSubpath()
    ctx.addPath(tag)
    ctx.setFillColor(ink)
    ctx.fillPath()
    ctx.setFillColor(bottom)
    ctx.fillEllipse(in: CGRect(x: 150, y: 55, width: 40, height: 40))
    // NFC arcs on the tag
    ctx.setStrokeColor(bottom)
    ctx.setLineWidth(14)
    ctx.setLineCap(.round)
    for r in [34.0, 62.0] {
        ctx.addArc(center: CGPoint(x: 40, y: 75), radius: r, startAngle: -0.8, endAngle: 0.8, clockwise: false)
        ctx.strokePath()
    }
    ctx.restoreGState()
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
draw(dark: false, to: dir.appending(path: "icon.png"))
draw(dark: true, to: dir.appending(path: "icon-dark.png"))
