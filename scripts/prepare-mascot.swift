// Split the shared SVG once at build time. The app can move the head,
// pupils, eyelids and eyebrows independently without a web view or Node.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let artwork = try String(contentsOfFile: "server/web/goose.svg", encoding: .utf8)
let avatar = try String(contentsOfFile: "server/web/favicon.svg", encoding: .utf8)

func render(_ name: String, _ svg: String, width: Int = 640) throws {
    let source = svg.replacingOccurrences(of: "<svg ", with: "<svg width=\"\(width)\" height=\"\(width)\" ")
    guard let image = NSImage(data: Data(source.utf8)),
          let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: width,
              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap)
    else { fatalError("Cannot rasterize \(name)") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    image.draw(in: NSRect(x: 0, y: 0, width: width, height: width))
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]), png.count > 5000
    else { fatalError("Missing mascot layer \(name)") }
    try png.write(to: out.appendingPathComponent(name + ".png"), options: .atomic)
}

guard let title = artwork.firstIndex(of: ">"),
      let face = artwork.range(of: "<!-- Plumage -->"),
      let eyes = artwork.range(of: "<g id=\"eyes\""),
      let bill = artwork.range(of: "<!-- Bill -->"),
      let hat = artwork.range(of: "<!-- Tilted cap -->"),
      title < face.lowerBound, face.lowerBound < eyes.lowerBound,
      eyes.lowerBound < bill.lowerBound, bill.lowerBound < hat.lowerBound
else { fatalError("Missing mascot SVG landmarks") }
let start = String(artwork[...title])
try render("pet-body", String(artwork[..<face.lowerBound]) + "</svg>")
try render("pet-face", start + artwork[face.upperBound..<eyes.lowerBound] + "</svg>")
try render("pet-bill", start + artwork[bill.upperBound..<hat.lowerBound] + "</svg>")
try render("pet-cap", start + artwork[hat.upperBound...])
try render("pet-icon", avatar.replacingOccurrences(of: "86 -15 464 406", with: "74 -60 488 488"), width: 1024)
