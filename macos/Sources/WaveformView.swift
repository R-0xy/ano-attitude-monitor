import AppKit

enum WaveformView {
  static let palette =
    axisColors + [
      0xdf89ff, 0xf6db56, 0xff6789, 0xceddff, 0x70ded7, 0x92da52, 0xaaaaff, 0xe49c72, 0xd0d973,
      0xf178cb, 0x81c8ed, 0xfad47b, 0xb5acff, 0xeff8ff, 0x77ffb3, 0xe98976, 0x88a0db,
    ]
  static let plot = NSRect(x: 212, y: 198, width: 974, height: 286)

  static func pill(_ i: Int) -> NSRect {
    let cols = i < 12 ? 6 : 8
    let col = i < 12 ? i % 6 : i - 12
    let row = i < 12 ? i / 6 : 2
    let step = 1064.0 / Double(cols)
    return NSRect(
      x: 146 + CGFloat(col) * step, y: 537 + CGFloat(row) * 45, width: step - 8, height: 34)
  }

  static func hit(_ p: NSPoint) -> Int? { names.indices.first { pill($0).contains(p) } }

  static func pillValue(_ value: Double, channel: Int) -> String {
    guard value.isFinite else { return "—" }
    if channel < 12 {
      let text = String(format: channel < 3 ? "%.2f" : "%.5g", value)
      return text.count <= 9 ? text : String(format: "%.2e", value)
    }
    let magnitude = abs(value)
    if magnitude >= 10_000 || (magnitude > 0 && magnitude < 0.01) {
      let text = String(format: "%.1e", value)
        .replacingOccurrences(of: "e+", with: "e")
        .replacingOccurrences(of: "e-0", with: "e-")
      // A negative mantissa and a two-digit negative exponent need one less digit.
      return text.count <= 7 ? text : String(format: "%.0e", value)
    }
    let text = String(format: magnitude >= 100 ? "%.1f" : "%.2f", value)
    return text.count <= 7 ? text : String(format: "%.0f", value)
  }

  static func right(_ value: String, _ x: CGFloat, _ y: CGFloat, _ c: Int) {
    let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
    let text = NSAttributedString(
      string: value, attributes: [.font: font, .foregroundColor: color(c)])
    text.draw(at: NSPoint(x: x - text.size().width, y: y - text.size().height / 2))
  }

  static func draw(_ m: ANOViewModel, hover: NSPoint?) {
    box(124, 78, 1100, 54)
    box(124, 144, 1100, 532, 0x0b192c)
    label("实时波形", 146, 169, 16, paper)
    let active = names.indices.filter { m.enabled[$0] }
    label(m.paused ? "暂停" : "\(active.count) / 20 通道", 240, 169, 12, 0xb5c6d9)
    right("采样点  \(m.samples.count) / \(m.limit)", 1194, 169, 0xb5c6d9)
    var extent = 0.0
    if m.auto {
      for s in m.samples {
        for i in active where s.data[i].isFinite { extent = max(extent, abs(s.data[i])) }
      }
    }
    let maxY = m.auto ? niceScale(extent * 1.06) : m.range
    let x = plot.minX
    let y = plot.minY
    let w = plot.width
    let h = plot.height
    for k in -4...4 {
      let py = y + h * CGFloat(4 - k) / 8
      stroke(.init(x: x, y: py), .init(x: x + w, y: py), k == 0 ? 0x708499 : 0x263b54)
      if k % 2 == 0 {
        right(String(format: "%.4g", Double(k) * maxY / 4), 200, py, 0xbdd0e8)
      }
    }
    let first = m.samples.first?.t ?? 0
    let duration = (m.samples.last?.t ?? 0) - first
    func px(_ t: Double) -> CGFloat { duration > 0 ? x + w * (t - first) / duration : x }
    for k in 0...10 {
      let p = x + w * CGFloat(k) / 10
      stroke(.init(x: p, y: y), .init(x: p, y: y + h), 0x263b54)
      if !m.samples.isEmpty && (k == 0 || duration >= 0.1 || (k == 10 && duration > 0)) {
        label(
          String(format: duration >= 0.1 ? "%.2fs" : "%.5fs", first + duration * Double(k) / 10),
          p, 507, 11, 0xaec1d7, true, true)
      }
    }
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: plot).addClip()
    for i in active {
      let path = NSBezierPath()
      var connected = false
      for s in m.samples {
        let v = s.data[i]
        guard v.isFinite else {
          connected = false
          continue
        }
        let p = NSPoint(x: px(s.t), y: y + h / 2 * (1 - max(-3, min(3, v / maxY))))
        if connected {
          path.line(to: p)
        } else {
          path.move(to: p)
          connected = true
          if duration == 0 { box(p.x - 2, p.y - 2, 4, 4, palette[i], 2) }
        }
      }
      path.lineWidth = 2.1
      path.lineJoinStyle = .round
      color(palette[i]).setStroke()
      path.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    for i in names.indices {
      let rect = pill(i)
      let on = m.enabled[i]
      let tint = palette[i]
      let shape = NSBezierPath(roundedRect: rect, xRadius: 17, yRadius: 17)
      (on ? color(tint).withAlphaComponent(0.14) : color(0x152840)).setFill()
      shape.fill()
      color(on ? tint : 0x2d425b).setStroke()
      shape.stroke()
      box(rect.minX + 11, rect.midY - 3.5, 7, 7, tint, 3.5)
      label(names[i], rect.minX + 24, rect.midY, 12, on ? tint : 0xc0d1e5, false, true)
      let v = m.samples.last?.data[i] ?? .nan
      right(pillValue(v, channel: i), rect.maxX - 11, rect.midY, on ? paper : 0xa9bdd5)
    }
    guard let hover, plot.contains(hover),
      let sample = m.samples.min(by: { abs(px($0.t) - hover.x) < abs(px($1.t) - hover.x) })
    else { return }
    let cursor = px(sample.t)
    let path = NSBezierPath()
    path.move(to: .init(x: cursor, y: y))
    path.line(to: .init(x: cursor, y: y + h))
    path.move(to: .init(x: x, y: hover.y))
    path.line(to: .init(x: x + w, y: hover.y))
    path.setLineDash([4, 4], count: 2, phase: 0)
    color(0xd1e6ff).withAlphaComponent(0.7).setStroke()
    path.stroke()
    let width: CGFloat = active.count > 10 ? 398 : 202
    let left = cursor + width + 18 < x + w ? cursor + 12 : cursor - width - 12
    drawOverlay(
      NSRect(x: left, y: y + 10, width: width, height: CGFloat(43 + min(10, active.count) * 21)),
      0x081526, 0x769bc4, 0.7)
    label(String(format: "t = %.6f s", sample.t), left + 14, y + 32, 12, paper, false, true)
    for (n, i) in active.enumerated() {
      let x0 = left + CGFloat(n / 10) * 196
      let y0 = y + CGFloat(55 + (n % 10) * 21)
      label(names[i], x0 + 14, y0, 12, palette[i], false, true)
      let value = sample.data[i]
      right(value.isFinite ? String(format: "%.8g", value) : "—", x0 + 186, y0, paper)
    }
  }
}
