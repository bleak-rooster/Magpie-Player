// Round 32 T5 (owner, 2026-12-06; D491): renders the Apple TV app's icon and top shelf from the phone's green cover
// (D44; scripts/render-app-icon.swift, the storyboard's "art-4": a forest-green diagonal field with a pale mint dome
// rising from the bottom centre). Writes the tvOS "App Icon & Top Shelf Image" brand assets into
// TV/Resources/Assets.xcassets:
//   - App Icon (400 x 240 @1x, 800 x 480 @2x) and App Icon - App Store (1280 x 768 @1x), each a layered image stack:
//     Back (the field, opaque), Middle (the dome's glow), Front (the dome). The TV's parallax lifts the dome off the field.
//   - Top Shelf Image (1920 x 720 @1x, 3840 x 1440 @2x) and Top Shelf Image Wide (2320 x 720 @1x, 4640 x 1440 @2x),
//     opaque, the same cover stretched across the shelf.
//   - MagpieMark (240 x 240 @1x, 480 x 480 @2x), the flattened cover for the welcome screen.
// Deterministic: no text, no dates, no randomness; two runs write byte-identical files (scripts/check-release.sh
// re-renders and compares, and pins the hash).
//   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift scripts/render-tv-icons.swift [Assets.xcassets]
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func rgb(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
            blue: CGFloat(v & 0xFF) / 255, alpha: a)
}

// The phone's light AppIcon colours (render-app-icon.swift, "AppIcon.png").
let fieldFrom = rgb(0x1B4332), fieldTo = rgb(0x40916C)
let domeTop = rgb(0xD8F3DC), domeBottom = rgb(0xB7E4C7), glow = rgb(0xB7E4C7, 0.22)

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let catalog = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1]
                  : "TV/Resources/Assets.xcassets")
let brand = catalog.appending(path: "App Icon & Top Shelf Image.brandassets")

enum Layer { case back, middle, front, flat }

/// The dome: centred at (50%, 110%) of the height, rx 26.5% and ry 58% of the height, as the phone's square icon.
func domeRect(width w: CGFloat, height h: CGFloat) -> CGRect {
    let cx = w * 0.5, cy = h * 1.10, rx = h * 0.265, ry = h * 0.58
    return CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry)
}

func render(_ layer: Layer, width: Int, height: Int) -> CGImage {
    let w = CGFloat(width), h = CGFloat(height)
    // The back layer and flat images are opaque (no alpha channel); the middle and front layers are transparent.
    let opaque = layer == .back || layer == .flat
    let info = opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: space, bitmapInfo: info) else { fatalError("context") }
    ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
    // Top-left origin, like CSS.
    ctx.translateBy(x: 0, y: h)
    ctx.scaleBy(x: 1, y: -1)
    let dome = domeRect(width: w, height: h)

    if layer == .back || layer == .flat {
        // Field: 135 degrees, top-left to bottom-right.
        let field = CGGradient(colorsSpace: space, colors: [fieldFrom, fieldTo] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(field, start: .zero, end: CGPoint(x: w, y: h), options: [])
    }
    if layer == .middle || layer == .flat {
        // Soft glow behind the dome so it lifts off the field.
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: h * 0.06, color: glow)
        ctx.setFillColor(domeBottom)
        ctx.fillEllipse(in: dome)
        ctx.restoreGState()
    }
    if layer == .front || layer == .flat {
        // Dome fill: gentle vertical gradient, lighter at the crown.
        ctx.saveGState()
        ctx.addEllipse(in: dome)
        ctx.clip()
        let grad = CGGradient(colorsSpace: space, colors: [domeTop, domeBottom] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: dome.midX, y: dome.minY), end: CGPoint(x: dome.midX, y: h),
                               options: [])
        ctx.restoreGState()
    }
    guard let image = ctx.makeImage() else { fatalError("image") }
    return image
}

func writePNG(_ image: CGImage, to url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fatalError("destination \(url.path)") }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("write \(url.path)") }
    print("wrote \(url.path)")
}

func writeJSON(_ text: String, to dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    do { try text.write(to: dir.appending(path: "Contents.json"), atomically: true, encoding: .utf8) }
    catch { fatalError("write \(dir.path)/Contents.json: \(error)") }
}

let infoJSON = """
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
"""

/// An image set of `layer` at width x height points, at each scale in `scales`.
func imageSet(_ dir: URL, _ layer: Layer, width: Int, height: Int, scales: [Int], name: String) {
    var entries: [String] = []
    for scale in scales {
        let file = "\(name)@\(scale)x.png"
        writePNG(render(layer, width: width * scale, height: height * scale), to: dir.appending(path: file))
        entries.append("""
            {
              "filename" : "\(file)",
              "idiom" : "tv",
              "scale" : "\(scale)x"
            }
        """)
    }
    writeJSON("{\n  \"images\" : [\n\(entries.joined(separator: ",\n"))\n  ],\n\(infoJSON)\n}\n", to: dir)
}

/// A layered image stack: Front, Middle, Back (top to bottom, as Xcode lists them).
func imageStack(_ name: String, width: Int, height: Int, scales: [Int]) {
    let stack = brand.appending(path: "\(name).imagestack")
    let layers: [(String, Layer)] = [("Front", .front), ("Middle", .middle), ("Back", .back)]
    for (layerName, layer) in layers {
        let dir = stack.appending(path: "\(layerName).imagestacklayer")
        writeJSON("{\n\(infoJSON)\n}\n", to: dir)
        imageSet(dir.appending(path: "Content.imageset"), layer, width: width, height: height, scales: scales,
                 name: layerName)
    }
    let list = layers.map { "    {\n      \"filename\" : \"\($0.0).imagestacklayer\"\n    }" }.joined(separator: ",\n")
    writeJSON("{\n\(infoJSON),\n  \"layers\" : [\n\(list)\n  ]\n}\n", to: stack)
}

// Start clean so a renamed or dropped file never lingers.
try? FileManager.default.removeItem(at: brand)
try? FileManager.default.removeItem(at: catalog.appending(path: "MagpieMark.imageset"))

imageStack("App Icon", width: 400, height: 240, scales: [1, 2])
imageStack("App Icon - App Store", width: 1280, height: 768, scales: [1])
imageSet(brand.appending(path: "Top Shelf Image.imageset"), .flat, width: 1920, height: 720, scales: [1, 2],
         name: "TopShelf")
imageSet(brand.appending(path: "Top Shelf Image Wide.imageset"), .flat, width: 2320, height: 720, scales: [1, 2],
         name: "TopShelfWide")
writeJSON("""
{
  "assets" : [
    {
      "filename" : "App Icon - App Store.imagestack",
      "idiom" : "tv",
      "role" : "primary-app-icon",
      "size" : "1280x768"
    },
    {
      "filename" : "App Icon.imagestack",
      "idiom" : "tv",
      "role" : "primary-app-icon",
      "size" : "400x240"
    },
    {
      "filename" : "Top Shelf Image Wide.imageset",
      "idiom" : "tv",
      "role" : "top-shelf-image-wide",
      "size" : "2320x720"
    },
    {
      "filename" : "Top Shelf Image.imageset",
      "idiom" : "tv",
      "role" : "top-shelf-image",
      "size" : "1920x720"
    }
  ],
\(infoJSON)
}

""", to: brand)

// The welcome screen's mark: the square cover, as the phone's icon.
imageSet(catalog.appending(path: "MagpieMark.imageset"), .flat, width: 240, height: 240, scales: [1, 2],
         name: "MagpieMark")
