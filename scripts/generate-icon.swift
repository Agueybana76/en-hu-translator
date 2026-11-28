import AppKit
import Foundation

// A local vector drawing, with no downloaded artwork or runtime dependency.
let target = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "App/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
let size = NSSize(width: 1024, height: 1024)
func drawIcon() {
NSColor(red: 0.07, green: 0.22, blue: 0.20, alpha: 1).setFill()
NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
let gradient = NSGradient(starting: NSColor(red: 0.17, green: 0.48, blue: 0.39, alpha: 1),
                          ending: NSColor(red: 0.05, green: 0.21, blue: 0.20, alpha: 1))!
gradient.draw(in: NSBezierPath(rect: NSRect(origin: .zero, size: size)), angle: -60)

func bubble(rect: NSRect, tailX: CGFloat, color: NSColor, label: String, textColor: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: 70, yRadius: 70).fill()
    let tail = NSBezierPath()
    tail.move(to: NSPoint(x: tailX, y: rect.minY + 12))
    tail.line(to: NSPoint(x: tailX + 85, y: rect.minY - 70))
    tail.line(to: NSPoint(x: tailX + 85, y: rect.minY + 12))
    tail.close()
    tail.fill()
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    (label as NSString).draw(in: NSRect(x: rect.minX, y: rect.minY + 70, width: rect.width, height: 170),
                             withAttributes: [.font: NSFont.systemFont(ofSize: 125, weight: .bold),
                                              .foregroundColor: textColor, .paragraphStyle: style])
}
bubble(rect: NSRect(x: 140, y: 470, width: 520, height: 340), tailX: 225,
       color: NSColor(red: 0.90, green: 0.97, blue: 0.92, alpha: 1), label: "EN",
       textColor: NSColor(red: 0.08, green: 0.31, blue: 0.28, alpha: 1))
bubble(rect: NSRect(x: 370, y: 230, width: 510, height: 340), tailX: 660,
       color: NSColor(red: 0.51, green: 0.84, blue: 0.69, alpha: 1), label: "HU",
       textColor: NSColor(red: 0.08, green: 0.31, blue: 0.28, alpha: 1))
}

var icons: [[String: String]] = []
func save(pixels: Int, filename: String) throws {
    guard let bitmapContext = CGContext(data: nil, width: pixels, height: pixels,
                                        bitsPerComponent: 8, bytesPerRow: pixels * 4,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
        throw NSError(domain: "IconDrawing", code: 1)
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmapContext, flipped: false)
    bitmapContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    drawIcon()
    NSGraphicsContext.restoreGraphicsState()
    guard let cgImage = bitmapContext.makeImage(),
          let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconDrawing", code: 2)
    }
    try png.write(to: target.appendingPathComponent(filename))
}
try save(pixels: 1024, filename: "ios-1024.png")
icons.append(["idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": "ios-1024.png"])
for pointSize in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let filename = "mac-\(pointSize)@\(scale)x.png"
        try save(pixels: pointSize * scale, filename: filename)
        icons.append(["idiom": "mac", "size": "\(pointSize)x\(pointSize)", "scale": "\(scale)x", "filename": filename])
    }
}
let manifest: [String: Any] = ["images": icons, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
    .write(to: target.appendingPathComponent("Contents.json"))
