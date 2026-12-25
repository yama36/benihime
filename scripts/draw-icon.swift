// Rebuild resources/AppIcon.icns with scripts/draw-icon.sh.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let cream = CGColor(red: 1, green: 0.961, blue: 0.884, alpha: 1)
let gradient = CGGradient(colorsSpace: rgb, colors: [
    CGColor(red: 0.33, green: 0.029, blue: 0.141, alpha: 1),
    CGColor(red: 0.77, green: 0.076, blue: 0.202, alpha: 1),
    CGColor(red: 0.998, green: 0.285, blue: 0.296, alpha: 1)
] as CFArray, locations: [0, 0.68, 1])!

for dimension in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = dimension * scale
        let size = CGFloat(pixels) / 1024
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: rgb,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: size, y: size)
        let frame = CGRect(x: 100, y: 100, width: 824, height: 824)
        let base = CGPath(roundedRect: frame, cornerWidth: 190, cornerHeight: 190, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -12 * size), blur: 26 * size,
                      color: CGColor(gray: 0, alpha: 0.25))
        ctx.addPath(base)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(base)
        ctx.clip()
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 400, y: 100),
                               end: CGPoint(x: 630, y: 924), options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])
        ctx.setLineCap(.round)
        ctx.setStrokeColor(cream)
        ctx.setFillColor(cream)
        ctx.setLineWidth(pixels <= 32 ? 48 : 38)
        let center = CGPoint(x: 512, y: 409)
        ctx.addArc(center: center, radius: 179, startAngle: 0, endAngle: .pi, clockwise: false)
        ctx.closePath()
        ctx.fillPath()
        for i in 1...5 {
            let angle = CGFloat(i) * .pi / 6
            let radius: CGFloat = i == 3 ? 349 : 312
            ctx.move(to: CGPoint(x: 512 + cos(angle) * 246, y: 409 + sin(angle) * 246))
            ctx.addLine(to: CGPoint(x: 512 + cos(angle) * radius, y: 409 + sin(angle) * radius))
        }
        ctx.move(to: CGPoint(x: 226, y: 408))
        ctx.addLine(to: CGPoint(x: 798, y: 408))
        ctx.move(to: CGPoint(x: 393, y: 306))
        ctx.addLine(to: CGPoint(x: 631, y: 306))
        ctx.strokePath()
        let suffix = scale == 2 ? "@2x" : ""
        let file = output.appendingPathComponent("icon_\(dimension)x\(dimension)\(suffix).png")
        let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
    }
}
