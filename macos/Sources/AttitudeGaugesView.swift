import AppKit

let ink = 0x152d45
let muted = 0x50667e
let blue = 0x1264ce
let paper = 0xffffff
let axisColors = [0x32e2b7, 0xff994c, 0x6ca7ff]
let pale = 0xedf2f8
func color(_ hex: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
    blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: Int = paper, _ r: CGFloat = 9)
{
  color(c).setFill()
  let path = NSBezierPath(
    roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
  path.fill()
  if c == paper && w > 60 {
    color(0xd8e2ee).setStroke()
    path.lineWidth = 0.65
    path.stroke()
  }
}
func drawOverlay(_ rect: NSRect, _ fill: Int, _ edge: Int, _ opacity: CGFloat) {
  let path = NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9)
  color(fill).withAlphaComponent(0.94).setFill()
  path.fill()
  color(edge).withAlphaComponent(opacity).setStroke()
  path.lineWidth = 0.85
  path.stroke()
}
func label(
  _ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 13, _ c: Int = ink,
  _ center: Bool = false, _ mono: Bool = false, _ bold: Bool = true
) {
  let weight: NSFont.Weight = bold ? .semibold : .regular
  let font =
    mono
    ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    : NSFont.systemFont(ofSize: size, weight: weight)
  let text = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color(c)])
  text.draw(at: NSPoint(x: x - (center ? text.size().width / 2 : 0), y: y - text.size().height / 2))
}
func stroke(_ a: NSPoint, _ b: NSPoint, _ c: Int, _ width: CGFloat = 1) {
  let p = NSBezierPath()
  p.move(to: a)
  p.line(to: b)
  p.lineWidth = width
  color(c).setStroke()
  p.stroke()
}
enum AttitudeGaugesView {
  static func scales() {
    for i in 0..<3 {
      let x: CGFloat = 783
      let y: CGFloat = 164 + CGFloat(i) * 202
      let tint = [0xd85208, 0x008766, blue][i]
      func point(_ b: CGFloat, _ d: CGFloat) -> NSPoint {
        NSPoint(x: x + cos(b) * d, y: y - sin(b) * d)
      }
      box(678, y - 86, 210, 194)
      label(["ROLL", "PITCH", "YAW"][i], x, y - 69, 13, tint, true, true)
      box(x - 56, y - 56, 112, 112, 0xf4f7fb, 56)
      for k in 0..<72 {
        let b = CGFloat(k) * CGFloat.pi / 36
        let major = k % 9 == 0
        stroke(point(b, major ? 47 : 52), point(b, 56), major ? ink : 0x8496ab, major ? 2 : 1)
        if major && i == 2 {
          let pos = point(b, 36)
          label(
            ["E", "NE", "N", "NW", "W", "SW", "S", "SE"][k / 9], pos.x, pos.y, k == 18 ? 13 : 10,
            k == 18 ? 0xd42e3f : ink, true)
        }
      }
      if i != 2 {
        stroke(point(0, 42), point(.pi, 42), 0x92a0b8)
        for degree in [-45, 0, 45] {
          let pt = point(CGFloat(degree) * .pi / 180, 70)
          label(degree == 45 ? "+45" : String(degree), pt.x, pt.y, 11, muted, true, true)
        }
      }
    }
  }
  static func needle(_ i: Int, at center: NSPoint) {
    let x = center.x, y = center.y
    let tint = [0xd85208, 0x008766, blue][i]
    let accent = axisColors[[1, 0, 2][i]]
    let b: CGFloat = 0
    func point(_ angle: CGFloat, _ d: CGFloat) -> NSPoint {
      NSPoint(x: x + cos(angle) * d, y: y - sin(angle) * d)
    }
    let needle = NSBezierPath()
    needle.move(to: point(b, i == 2 ? 29 : 54))
    needle.line(to: point(b + .pi / 2, 3.8))
    needle.line(to: point(b, i == 2 ? -19 : -54))
    needle.line(to: point(b - .pi / 2, 3.8))
    needle.close()
    color(accent).setFill()
    needle.fill()
    color(tint).setStroke()
    needle.lineWidth = 1
    needle.stroke()
    stroke(point(b, -4), point(b, i == 2 ? -19 : -50), ink, 2.4)
    box(x - 6, y - 6, 12, 12, ink, 6)
    box(x - 2, y - 2, 4, 4, paper, 2)
  }
  static func telemetry(_ m: ANOViewModel) {
    box(900, 78, 324, 172)
    label("原始 int16", 1062, 235, 10, muted, true, true, false)
    for col in 0..<3 {
      let x: CGFloat = 954 + CGFloat(col) * 92
      label(["ACC", "GYRO", "MAG"][col], x + 34, 101, 13, muted, true, true)
      for row in 0..<3 {
        let y: CGFloat = 136 + CGFloat(row) * 36
        if col == 0 { label(["X", "Y", "Z"][row], 926, y, 13, muted, true, true) }
        box(x - 10, y - 15, 86, 30, pale, 5)
        label(m.hasSensors ? String(m.sensors[col * 3 + row]) : "—", x + 33, y, 17, ink, true, true)
      }
    }
    let values =
      m.remote ?? ([1000] + Array(repeating: 1500, count: 8))
    box(900, 262, 324, 276)
    label("RC    遥控通道", 918, 285, 14)
    let rcCode = m.mode == .v4 ? "03" : "AE"
    label(m.remote == nil ? "未收 \(rcCode) · 基准值" : "0x" + rcCode, 1150, 285, 11, muted, true)
    for i in 0..<9 {
      let y: CGFloat = 316 + CGFloat(i) * 25
      label(
        ["THROT", "YAW", "ROLL", "PITCH", "AUX1", "AUX2", "AUX3", "AUX4", "AUX5"][i], 918, y, 12,
        muted, false, true)
      box(974, y - 5, 173, 10, pale, 3)
      let fraction = min(max(CGFloat(values[i] - 1000) / 1000, 0), 1)
      box(974, y - 5, max(2, 173 * fraction), 10, i < 4 ? 0x109c88 : 0x64b7ab, 3)
      label(String(values[i]), 1184, y, 13, ink, true, true)
    }
    box(900, 550, 202, 126)
    box(1114, 550, 110, 126)
    let lower = (m.motors?.max() ?? 0) > 1000 ? 1000 : 0
    label("电机 PWM", 916, 570, 13)
    label(lower == 0 ? "0–1000" : "1000–2000 µs", 1043, 570, 10, muted, true, true, false)
    for i in 0..<4 {
      let x: CGFloat = 934 + CGFloat(i) * 44
      let v = m.motors?[i] ?? 0
      let h = min(max(CGFloat(v - lower) * 0.045, 0), 45)
      box(x - 11, 600, 22, 45, pale, 3)
      if h > 0 { box(x - 11, 645 - h, 22, h, 0xee8532, 2) }
      label(m.motors == nil ? "—" : "\(v)", x, 592, 11, ink, true, true)
      label("M\(i+1)", x, 660, 11, muted, true, true)
    }
    let voltage = m.voltage ?? 0
    let cells = ceil(max(4.2, voltage) / 4.2)
    let perCell = voltage / cells
    let h = min(perCell / 4.2, 1) * 58
    let battery = perCell < 3.4 ? 0xcd3448 : (perCell < 3.65 ? 0xdf8c0d : 0x009574)
    label(m.voltage == nil ? "电压" : "电压 · \(Int(cells))S", 1169, 570, 13, ink, true)
    box(1154, 586, 30, 58, pale, 4)
    if h > 0 { box(1154, 644 - h, 30, h, battery, 4) }
    label(
      m.voltage == nil ? "—" : String(format: "%.2f V", voltage), 1169, 660, 15,
      m.voltage != nil && perCell < 3.65 ? battery : ink, true, true)
  }
}
