import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
           cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func fill(_ context: CGContext, _ path: CGPath, with color: CGColor) {
    context.addPath(path)
    context.setFillColor(color)
    context.fillPath()
}

func gradient(_ context: CGContext, _ path: CGPath, from top: UInt32, to bottom: UInt32,
              start: CGPoint, end: CGPoint) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    let colors = [color(top), color(bottom)] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: nil) {
        context.drawLinearGradient(gradient, start: start, end: end,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    context.restoreGState()
}

func draw(size: Int) throws -> Data {
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)

    let tile = rounded(102, 102, 820, 820, 184)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -16), blur: 30, color: color(0x001A45, alpha: 0.27))
    fill(context, tile, with: color(0x134FBC))
    context.restoreGState()
    gradient(context, tile, from: 0x72D5FF, to: 0x2355DA,
             start: CGPoint(x: 230, y: 924), end: CGPoint(x: 774, y: 152))
    context.addPath(rounded(105, 105, 814, 814, 181))
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.35))
    context.setLineWidth(5)
    context.strokePath()

    let board = rounded(281, 226, 462, 526, 82)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -18), blur: 28, color: color(0x082D86, alpha: 0.40))
    fill(context, board, with: color(0xACDBFF))
    context.restoreGState()
    gradient(context, board, from: 0xD7F2FF, to: 0x99CCFD,
             start: CGPoint(x: 360, y: 750), end: CGPoint(x: 640, y: 227))

    let paper = rounded(319, 266, 386, 448, 56)
    gradient(context, paper, from: 0xFFFFFF, to: 0xE5F2FF,
             start: CGPoint(x: 397, y: 712), end: CGPoint(x: 628, y: 264))

    fill(context, rounded(472, 741, 80, 68, 34), with: color(0xE8F8FF))
    let clasp = rounded(398, 664, 228, 100, 36)
    gradient(context, clasp, from: 0xFFFFFF, to: 0xBCDEFF,
             start: CGPoint(x: 512, y: 767), end: CGPoint(x: 512, y: 657))
    fill(context, rounded(391, 543, 242, 27, 13), with: color(0x2C7DDD))
    fill(context, rounded(391, 465, 192, 27, 13), with: color(0x5B9CE8))
    fill(context, rounded(391, 387, 151, 27, 13), with: color(0x8BB8ED))

    guard let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png
}

for nominal in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(nominal)x\(nominal)\(suffix).png"
        try draw(size: nominal * scale).write(to: directory.appendingPathComponent(name))
    }
}
