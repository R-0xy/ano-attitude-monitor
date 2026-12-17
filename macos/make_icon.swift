import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for n in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let side = n * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    ctx.scaleBy(x: CGFloat(side) / 100, y: CGFloat(side) / 100)
    func rgb(_ hex: Int) -> CGColor {
      CGColor(
        srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    let tile = CGPath(
      roundedRect: CGRect(x: 6, y: 6, width: 88, height: 88), cornerWidth: 20, cornerHeight: 20,
      transform: nil)
    ctx.addPath(tile)
    ctx.clip()
    let colors = [rgb(0x061025), rgb(0x132f59), rgb(0x275084), rgb(0x4474ac)]
    let gradient = CGGradient(
      colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray,
      locations: [0, 0.62, 0.88, 1])!
    ctx.drawLinearGradient(
      gradient, start: CGPoint(x: 65, y: 5), end: CGPoint(x: 36, y: 96),
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let small = side <= 32
    if !small {
      ctx.addPath(tile)
      ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.34))
      ctx.setLineWidth(1.6)
      ctx.strokePath()
    }
    ctx.translateBy(x: 50, y: 50)
    ctx.setLineCap(.round)
    for x: CGFloat in [-19, 19] {
      for y: CGFloat in [-19, 19] {
        let tint = rgb(y > 0 ? 0x3cf4fa : 0xff994c)
        ctx.setLineWidth(small ? 6.8 : 5.2)
        ctx.setStrokeColor(rgb(0xe5f4ff))
        ctx.move(to: .zero)
        ctx.addLine(to: CGPoint(x: x, y: y))
        ctx.strokePath()
        ctx.setLineWidth(small ? 5.7 : 4.1)
        ctx.setStrokeColor(tint)
        ctx.strokeEllipse(in: CGRect(x: x - 12, y: y - 12, width: 24, height: 24))
        if !small {
          ctx.setFillColor(tint)
          ctx.fillEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
        }
      }
    }
    let core = CGPath(
      roundedRect: CGRect(x: -9, y: -11, width: 18, height: 22), cornerWidth: 5, cornerHeight: 5,
      transform: nil)
    ctx.addPath(core)
    ctx.setFillColor(rgb(0xf43c50))
    ctx.setStrokeColor(rgb(0xffffff))
    ctx.setLineWidth(small ? 2 : 1.6)
    ctx.drawPath(using: .fillStroke)
    if !small {
      ctx.move(to: CGPoint(x: 0, y: 7))
      ctx.addLine(to: CGPoint(x: -5, y: -4))
      ctx.addLine(to: CGPoint(x: 0, y: -2))
      ctx.addLine(to: CGPoint(x: 5, y: -4))
      ctx.setFillColor(rgb(0xffffff))
      ctx.fillPath()
    }
    let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(
      to: output.appendingPathComponent(name))
  }
}
