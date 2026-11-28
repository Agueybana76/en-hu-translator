import AppKit
import Foundation

// Layered tvOS artwork generated from the same speech-bubble design as the
// iPhone/Mac icon. No external artwork or image-processing dependency.
let root = URL(fileURLWithPath: "AppTV/TVAssets.xcassets/TVBrand.brandassets", isDirectory: true)
let info: [String: Any] = ["author": "xcode", "version": 1]

func json(_ value: [String: Any], at url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]).write(to: url)
}

func drawBubbles() {
    func bubble(_ rect: NSRect, tail: CGFloat, text: String, color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 48, yRadius: 48).fill()
        let path = NSBezierPath()
        path.move(to: .init(x: tail, y: rect.minY + 8))
        path.line(to: .init(x: tail + 64, y: rect.minY - 54))
        path.line(to: .init(x: tail + 64, y: rect.minY + 8))
        path.close(); path.fill()
        let style = NSMutableParagraphStyle(); style.alignment = .center
        (text as NSString).draw(in: rect.insetBy(dx: 20, dy: 58), withAttributes: [
            .font: NSFont.systemFont(ofSize: 105, weight: .bold),
            .foregroundColor: NSColor(red: 0.07, green: 0.28, blue: 0.24, alpha: 1), .paragraphStyle: style
        ])
    }
    bubble(NSRect(x: 250, y: 365, width: 490, height: 270), tail: 320, text: "EN",
           color: NSColor(red: 0.9, green: 0.97, blue: 0.92, alpha: 1))
    bubble(NSRect(x: 535, y: 170, width: 490, height: 270), tail: 855, text: "HU",
           color: NSColor(red: 0.51, green: 0.84, blue: 0.69, alpha: 1))
}

func png(width: Int, height: Int, background: Bool, foreground: Bool, shelf: Bool, at url: URL) throws {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    if background {
        let gradient = NSGradient(starting: NSColor(red: 0.17, green: 0.48, blue: 0.39, alpha: 1),
                                  ending: NSColor(red: 0.05, green: 0.21, blue: 0.20, alpha: 1))!
        gradient.draw(in: NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)), angle: -60)
    }
    if foreground {
        context.saveGState()
        let scale = CGFloat(height) / 768
        context.scaleBy(x: scale, y: scale)
        if shelf { context.translateBy(x: -60, y: 0) }
        drawBubbles()
        if shelf {
            ("Family Translator" as NSString).draw(at: NSPoint(x: 1150, y: 380), withAttributes: [
                .font: NSFont.systemFont(ofSize: 105, weight: .semibold), .foregroundColor: NSColor.white
            ])
            ("English ↔ Magyar" as NSString).draw(at: NSPoint(x: 1155, y: 280), withAttributes: [
                .font: NSFont.systemFont(ofSize: 60), .foregroundColor: NSColor.white.withAlphaComponent(0.85)
            ])
        }
        context.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()
    let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
    try data.write(to: url)
}

func stack(_ name: String, width: Int, height: Int) throws {
    let folder = root.appendingPathComponent(name + ".imagestack")
    for layer in ["Front", "Back"] {
        let layerFolder = folder.appendingPathComponent(layer + ".imagestacklayer")
        let imageFolder = layerFolder.appendingPathComponent("Content.imageset")
        try FileManager.default.createDirectory(at: imageFolder, withIntermediateDirectories: true)
        var images: [[String: String]] = []
        for scale in [1, 2] {
            let filename = "\(layer)-\(scale)x.png"
            try png(width: width * scale, height: height * scale, background: layer == "Back",
                    foreground: layer == "Front", shelf: false, at: imageFolder.appendingPathComponent(filename))
            images.append(["idiom": "tv", "scale": "\(scale)x", "filename": filename])
        }
        try json(["images": images, "info": info], at: imageFolder.appendingPathComponent("Contents.json"))
        try json(["info": info], at: layerFolder.appendingPathComponent("Contents.json"))
    }
    try json(["layers": [["filename": "Front.imagestacklayer"], ["filename": "Back.imagestacklayer"]],
              "info": info], at: folder.appendingPathComponent("Contents.json"))
}

func shelf(_ name: String, width: Int) throws {
    let folder = root.appendingPathComponent(name + ".imageset")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var images: [[String: String]] = []
    for scale in [1, 2] {
        let filename = "shelf-\(scale)x.png"
        try png(width: width * scale, height: 720 * scale, background: true, foreground: true,
                shelf: true, at: folder.appendingPathComponent(filename))
        images.append(["idiom": "tv", "scale": "\(scale)x", "filename": filename])
    }
    try json(["images": images, "info": info], at: folder.appendingPathComponent("Contents.json"))
}

try stack("Large", width: 1280, height: 768)
try stack("Small", width: 400, height: 240)
try shelf("TopShelf", width: 1920)
try shelf("TopShelfWide", width: 2320)
try json(["assets": [
    ["size": "1280x768", "idiom": "tv", "filename": "Large.imagestack", "role": "primary-app-icon"],
    ["size": "400x240", "idiom": "tv", "filename": "Small.imagestack", "role": "primary-app-icon"],
    ["size": "1920x720", "idiom": "tv", "filename": "TopShelf.imageset", "role": "top-shelf-image"],
    ["size": "2320x720", "idiom": "tv", "filename": "TopShelfWide.imageset", "role": "top-shelf-image-wide"]
], "info": info], at: root.appendingPathComponent("Contents.json"))
try json(["info": info], at: root.deletingLastPathComponent().appendingPathComponent("Contents.json"))
