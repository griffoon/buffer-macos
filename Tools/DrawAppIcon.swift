import AppKit

struct Palette {
    var tile: (UInt32, UInt32)
    var board: (UInt32, UInt32)
    var paper: (UInt32, UInt32)
    var clip: (UInt32, UInt32)

    static let light = Palette(
        tile: (0xF3F7FC, 0xB6C6DA), board: (0x6796C3, 0x356B9C),
        paper: (0xFFFFFF, 0xD4E6F2), clip: (0x578BAC, 0x2B5A80)
    )
    static let dark = Palette(
        tile: (0x393C42, 0x181A20), board: (0x507DA6, 0x2D485F),
        paper: (0xECF7FF, 0x95BBD9), clip: (0x93C7ED, 0x427BAE)
    )
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let canvas = CGRect(x: 0, y: 0, width: 1024, height: 1024)
let assets = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/AppIcon.icon/Assets")

func mask(_ name: String) throws -> CGImage {
    let url = assets.appendingPathComponent(name).appendingPathExtension("svg")
    guard let image = NSImage(contentsOf: url),
          let mask = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
    }
    return mask
}

let board = try mask("Board")
let paper = try mask("Paper")
let clip = try mask("Clip")

func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func gradient(_ context: CGContext, _ colors: (UInt32, UInt32), top: CGFloat, bottom: CGFloat) {
    let stops = [color(colors.0), color(colors.1)] as CFArray
    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: stops, locations: nil) else { return }
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: top), end: CGPoint(x: 512, y: bottom),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func drawLayer(_ context: CGContext, mask: CGImage, colors: (UInt32, UInt32),
               top: CGFloat, bottom: CGFloat, shadow: CGFloat) {
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -shadow / 2), blur: shadow,
                      color: color(0x10233A, alpha: 0.42))
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.saveGState()
    context.clip(to: canvas, mask: mask)
    gradient(context, colors, top: top, bottom: bottom)
    context.restoreGState()
    context.endTransparencyLayer()
    context.restoreGState()
}

func draw(size: Int, palette: Palette) throws -> Data {
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)

    let tile = CGPath(roundedRect: CGRect(x: 102, y: 102, width: 820, height: 820),
                      cornerWidth: 184, cornerHeight: 184, transform: nil)
    context.setShadow(offset: CGSize(width: 0, height: -11), blur: 25, color: color(0x17202D, alpha: 0.30))
    context.addPath(tile)
    context.setFillColor(color(palette.tile.1))
    context.fillPath()
    context.setShadow(offset: .zero, blur: 0)

    context.saveGState()
    context.addPath(tile)
    context.clip()
    gradient(context, palette.tile, top: 922, bottom: 102)
    context.addPath(tile)
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.40))
    context.setLineWidth(9)
    context.strokePath()
    drawLayer(context, mask: board, colors: palette.board, top: 781, bottom: 217, shadow: 30)
    drawLayer(context, mask: paper, colors: palette.paper, top: 731, bottom: 270, shadow: 16)
    drawLayer(context, mask: clip, colors: palette.clip, top: 837, bottom: 683, shadow: 18)
    context.restoreGState()

    guard let image = context.makeImage(),
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png
}

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for nominal in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(nominal)x\(nominal)\(suffix).png"
        try draw(size: nominal * scale, palette: .light).write(to: directory.appendingPathComponent(name))
    }
}

if CommandLine.arguments.count > 2 {
    let previews = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true)
    try draw(size: 384, palette: .light).write(to: previews.appendingPathComponent("Buffer-Light.png"))
    try draw(size: 384, palette: .dark).write(to: previews.appendingPathComponent("Buffer-Dark.png"))
}
