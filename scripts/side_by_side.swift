// Panel and app screenshots side by side, both at 390×844 points.
// Usage: swift scripts/side_by_side.swift <panel dir> <app dir> <app device suffix> <out dir>
// For each <panel dir>/<name>.png it looks for <app dir>/<name>-<suffix>.png and writes
// <out dir>/<name>.png: the panel left, the app right, labelled.
import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 5 else {
    FileHandle.standardError.write(Data("usage: side_by_side.swift <panel dir> <app dir> <suffix> <out dir>\n".utf8))
    exit(1)
}
let (panelDir, appDir, suffix, outDir) = (args[1], args[2], args[3], args[4])
let size = CGSize(width: 390, height: 844)
let gap: CGFloat = 24, header: CGFloat = 32, pad: CGFloat = 16

func load(_ path: String) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

func label(_ text: String, at point: CGPoint, in context: CGContext, dark: Bool) {
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 15, nil)
    let color = dark ? NSColor(white: 0.92, alpha: 1) : NSColor(white: 0.15, alpha: 1)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
        .font: font, .foregroundColor: color,
    ]))
    context.textPosition = point
    CTLineDraw(line, context)
}

try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
let names = (try FileManager.default.contentsOfDirectory(atPath: panelDir)).filter { $0.hasSuffix(".png") }.sorted()
var written = 0, missing: [String] = []
/// Panel screens whose app screenshot has another number (the app's 34–38 were taken before the panel's 34–36).
let appNames = ["34-find-washer": "39-find-washer", "35-washer-roles": "40-washer-roles", "36-dry-by-hand": "41-dry-by-hand",
                "37-flow": "42-flow", "38-flow-drying": "43-flow-drying",
                // 1.7: the per-card purchase review (the panel shows care as its own step, like the app).
                "39-review-owner": "44-review-owner", "40-review-care": "46-review-care",
                "41-review-finish": "47-review-finish", "42-review-details": "45-review-details"]
for file in names {
    let name = String(file.dropLast(4))
    guard let panel = load("\(panelDir)/\(file)") else { continue }
    let theme = name.hasSuffix("-dark") ? "-dark" : "-light"
    let base = String(name.dropLast(theme.count))
    let appName = (appNames[base] ?? base) + theme
    guard let app = load("\(appDir)/\(appName)-\(suffix).png") else { missing.append(name); continue }
    let dark = name.hasSuffix("-dark")
    let width = pad * 2 + size.width * 2 + gap, height = pad * 2 + header + size.height
    guard let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
    context.setFillColor(dark ? CGColor(gray: 0.08, alpha: 1) : CGColor(gray: 0.96, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.interpolationQuality = .high
    let left = CGRect(x: pad, y: pad, width: size.width, height: size.height)
    let right = CGRect(x: pad + size.width + gap, y: pad, width: size.width, height: size.height)
    context.draw(panel, in: left)
    context.draw(app, in: right)
    context.setStrokeColor(dark ? CGColor(gray: 0.3, alpha: 1) : CGColor(gray: 0.8, alpha: 1))
    context.stroke(left.insetBy(dx: -0.5, dy: -0.5))
    context.stroke(right.insetBy(dx: -0.5, dy: -0.5))
    label("Panel (390×844)", at: CGPoint(x: left.minX, y: pad + size.height + 10), in: context, dark: dark)
    label("App (\(suffix.replacingOccurrences(of: "-", with: " ")), 390×844 pt)", at: CGPoint(x: right.minX, y: pad + size.height + 10),
          in: context, dark: dark)
    guard let image = context.makeImage(),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "\(outDir)/\(name).png") as CFURL,
                                                     UTType.png.identifier as CFString, 1, nil) else { continue }
    CGImageDestinationAddImage(dest, image, nil)
    if CGImageDestinationFinalize(dest) { written += 1 }
}
print("wrote \(written) side-by-side images to \(outDir)")
if !missing.isEmpty { print("no app screenshot for: \(missing.joined(separator: ", "))") }
