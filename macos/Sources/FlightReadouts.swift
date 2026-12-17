import AppKit

// Keep a small atlas of the numeric glyphs in each readout style. During live
// reception Core Animation moves the needles and changes only the changed digits.
private func bitmap(_ size: NSSize, draw: () -> Void) -> CGImage {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
    pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = size
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  let context = NSGraphicsContext(bitmapImageRep: rep)!
  context.cgContext.translateBy(x: 0, y: size.height)
  context.cgContext.scaleBy(x: 1, y: -1)
  NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
  draw()
  return rep.cgImage!
}

private final class AngleDisplay {
  private var atlas = [Character: CGImage]()
  private var digits = [CALayer]()
  private var last = ""
  private let center: NSPoint
  private let advance: CGFloat

  init(parent: CALayer, center: NSPoint, font: CGFloat, rgb: Int) {
    self.center = center
    let face = NSFont.monospacedSystemFont(ofSize: font, weight: .semibold)
    advance = ("0" as NSString).size(withAttributes: [.font: face]).width
    let size = NSSize(width: ceil(advance)+2, height: ceil(font*1.5))
    for c in "+-0123456789.°" {
      atlas[c] = bitmap(size) {
        label(String(c), size.width/2, size.height/2, font, rgb, true, true)
      }
    }
    for _ in 0..<10 {
      let digit = CALayer()
      digit.bounds.size = size
      parent.addSublayer(digit)
      digits.append(digit)
    }
  }

  func set(_ value: Double) {
    let text = String(format: "%+.2f°", value)
    guard text != last else { return }
    let glyphs = Array(text)
    let previous = Array(last)
    for (i, digit) in digits.enumerated() {
      if i >= glyphs.count {
        if i < previous.count { digit.contents = nil }
        continue
      }
      if previous.count != glyphs.count {
        digit.position = CGPoint(x: center.x + (CGFloat(i) - CGFloat(glyphs.count-1)/2)*advance, y: center.y)
      }
      if i >= previous.count || previous[i] != glyphs[i] { digit.contents = atlas[glyphs[i]] }
    }
    last = text
  }
}

// A transparent view in dashboard coordinates. The same layers are composited
// into exported PNGs, independent of the screen backing scale or window focus.
final class FlightReadouts: NSView {
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  private var needles = [CALayer]()
  private var dial = [AngleDisplay](), hud = [AngleDisplay]()
  let graphics = CALayer()
  private var previous: Angles?

  func install() {
    wantsLayer = true
    graphics.frame = bounds
    layer?.addSublayer(graphics)
    let card = CALayer()
    card.frame = CGRect(x: 136, y: 90, width: 170, height: 103)
    card.contents = bitmap(card.frame.size) {
      drawOverlay(NSRect(x: 2, y: 2, width: 166, height: 99), 0x0b192c, 0x89add0, 0.5)
      label("3D_SHOW", 16, 19, 13, paper, false, true)
      for (i, name) in ["ROLL", "PITCH", "YAW"].enumerated() {
        label(name, 16, CGFloat(40 + i*21), 16, axisColors[[1,0,2][i]], false, true)
      }
    }
    graphics.addSublayer(card)
    for i in 0..<3 {
      let y = CGFloat(164 + i * 202)
      let needle = CALayer()
      needle.frame = CGRect(x: 727, y: y-56, width: 112, height: 112)
      needle.contents = bitmap(needle.frame.size) {
        AttitudeGaugesView.needle(i, at: NSPoint(x: 56, y: 56))
      }
      graphics.addSublayer(needle)
      needles.append(needle)
      dial.append(AngleDisplay(parent: graphics, center: .init(x: 783, y: y+81),
                               font: 27, rgb: [0xd85208, 0x008766, blue][i]))
      hud.append(AngleDisplay(parent: graphics, center: .init(x: 252, y: CGFloat(130+i*21)),
                              font: 16, rgb: axisColors[[1,0,2][i]]))
    }
  }

  func update(_ angles: Angles) {
    guard angles != previous else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (i, value) in [angles.roll, angles.pitch, angles.yaw].enumerated() {
      let radians = (i == 2 ? value-90 : -value) * .pi / 180
      needles[i].setAffineTransform(CGAffineTransform(rotationAngle: radians))
      dial[i].set(value)
      hud[i].set(value)
    }
    CATransaction.commit()
    previous = angles
  }
}
