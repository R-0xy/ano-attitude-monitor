import AppKit
import SceneKit
import UniformTypeIdentifiers

let tabs = ["飞控状态", "波形显示", "高级收码", "基本功能", "飞控设置"]
let rates = [9600, 19200, 38400, 57600, 115200, 230400, 460800, 500000, 921600, 1_000_000]
let limits = [100, 200, 500, 1000, 2000]
let ranges = [30.0, 90, 180, 500, 2000, 32768]

final class Dashboard: NSView {
  override var isOpaque: Bool { true }
  override var isFlipped: Bool { true }
  let m = ANOViewModel(), scene = QuadSceneView()
  var page = 0, ports = [String](), manual = "", generation = 0
  var controls = [String: NSControl]()
  let input = NSTextField()
  var hex = true
  var dragging = false {
    didSet { scene.view.preferredFramesPerSecond = dragging ? 60 : 30 }
  }
  let log = FrameLog()
  var permanent = Set<String>()
  var labels = [String]()
  var showSystem = false, usePrefs = true
  var defaults = UserDefaults.standard
  var hover: NSPoint?
  var hz = 0, phase = 0.0
  private var lastTick = 0.0, demoSlot = -1
  var lastRevision = -1
  var lastBytes = 0
  var lastLogRefresh = -1.0
  var exportHz: Int?
  var refreshTime = 0.0
  var capture: String?
  var captureStarted = false
  var exporting = false
  private var exportImage: NSImage?
  private let readouts = FlightReadouts()
  private let gaugeArea = NSRect(x: 676, y: 76, width: 214, height: 602)
  private let telemetryArea = NSRect(x: 898, y: 76, width: 328, height: 602)
  private let commandArea = NSRect(x: 122, y: 578, width: 544, height: 100)
  private let footer = NSRect(x: 110, y: 680, width: 1130, height: 40)
  private let rateArea = NSRect(x: 1110, y: 12, width: 115, height: 40)
  private struct Telemetry: Equatable {
    let sensors: [Int]?
    let remote, motors: [Int]?
    let voltage: Double?
    init(_ model: ANOViewModel) {
      sensors = model.hasSensors ? model.sensors : nil
      remote = model.remote
      motors = model.motors
      voltage = model.voltage
    }
  }
  private var lastTelemetry: Telemetry?
  private var footerPending = false
  private var lastFooterTime = -1.0
  let viewport = NSRect(x: 124, y: 78, width: 540, height: 492)
  var active: Bool { m.serial.isOpen || m.demo }

  func install(_ item: NSControl, _ id: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int = 30) {
    item.frame = NSRect(x: x, y: y, width: w, height: h)
    item.identifier = NSUserInterfaceItemIdentifier(id)
    if item === input { input.cell?.sendsActionOnEndEditing = false }
    item.target = self
    item.action = #selector(action(_:))
    item.font = .systemFont(ofSize: 12, weight: .medium)
    controls[id] = item
    addSubview(item)
  }
  func button(
    _ id: String, _ title: String, _ x: Int, _ y: Int, _ width: Int, _ checked: Bool? = nil
  ) {
    let b = NSButton(title: title, target: nil, action: nil)
    b.bezelStyle = .rounded
    if let checked {
      b.setButtonType(.switch)
      b.state = checked ? .on : .off
    }
    install(b, id, x, y, width)
  }
  func list(_ id: String, _ items: [String], _ selected: Int, _ x: Int, _ y: Int, _ width: Int) {
    let p = NSPopUpButton(frame: .zero, pullsDown: false)
    p.addItems(withTitles: items)
    if items.indices.contains(selected) { p.selectItem(at: selected) }
    install(p, id, x, y, width)
  }
  private var usbPaths = Set<String>()
  private var preferredUSB: String?
  private var debuggerOnly = false
  private var connectionError = ""

  var connectionHint: String {
    if m.demo { return "" }
    if m.serial.isOpen {
      return m.now >= 2 && m.received == 0 && m.note.isEmpty
        ? "串口已打开，尚未收到数据。请检查 TX / RX 接线、波特率和设备发送状态" : ""
    }
    if !connectionError.isEmpty { return connectionError }
    guard usbPaths.isEmpty && manual.isEmpty else { return "" }
    let reason = debuggerOnly ? "当前 ST-Link 未提供虚拟串口" : "未检测到 USB 串口"
    return reason + "，请另接开发板 USB-UART（CH340 / CP210x）数据线"
  }

  func scan() {
    guard capture == nil else {
      updatePorts([], stLink: false)
      return
    }
    let devices = SerialPortDiscovery.listPorts(includeSystemPorts: showSystem)
    updatePorts(devices, stLink: !devices.contains(where: \.isUSB) && SerialPortDiscovery.hasSTLinkWithoutVCP())
  }

  func updatePorts(_ devices: [SerialPortInfo], stLink: Bool) {
    let previousHint = connectionHint
    debuggerOnly = stLink
    let current = Set(devices.filter(\.isUSB).map(\.path))
    if let arrival = devices.first(where: { $0.isUSB && !usbPaths.contains($0.path) }),
      !m.serial.isOpen && manual.isEmpty
    {
      preferredUSB = arrival.path
      m.path = arrival.path
      connectionError = ""
    }
    usbPaths = current
    if connectionHint != previousHint { needsDisplay = true }
    var ordered = devices
    if let i = ordered.firstIndex(where: { $0.path == preferredUSB }) {
      let selected = ordered.remove(at: i)
      ordered.insert(selected, at: 0)
    }
    var found = ordered.map(\.path)
    var titles = ordered.map(\.displayLabel)
    for path in [manual, m.serial.isOpen ? m.path : ""] where !path.isEmpty && !found.contains(path)
    {
      found.insert(path, at: 0)
      titles.insert((path as NSString).lastPathComponent, at: 0)
    }
    guard ports != found || titles != labels else { return }
    ports = found
    labels = titles
    if !ports.contains(m.path) { m.path = ports.first ?? "" }
    if let p = controls["port"] as? NSPopUpButton {
      p.removeAllItems()
      p.addItems(withTitles: titles.isEmpty ? ["无串口"] : titles)
    }
    syncControls()
  }

  func buildToolbar() {
    scene.view.frame = viewport
    addSubview(scene.view)
    readouts.frame = bounds
    readouts.install()
    addSubview(readouts)
    list("port", ["无串口"], 0, 118, 16, 251)
    button("refresh", "↻", 370, 16, 36)
    list("rate", rates.map(String.init), rates.firstIndex(of: m.config.baudRate) ?? 4, 407, 16, 101)
    button("open", "打开串口", 510, 16, 89)
    list("mode", ProtocolMode.allCases.map(\.title), 0, 604, 16, 176)
    button("demo", "模拟演示", 784, 16, 93)
    button("png", "保存截图", 880, 16, 92)
    controls["png"]?.toolTip = "⌘⇧S"
    permanent = Set(controls.keys)
    scan()
    show(0, initial: true)
  }

  private func syncScene() {
    let powered = m.hasActiveMotors
    if let toggle = controls["opt3"] as? NSButton {
      if toggle.isEnabled != powered { toggle.isEnabled = powered }
      let state: NSControl.StateValue = powered && scene.showRotors ? .on : .off
      if toggle.state != state { toggle.state = state }
    }
    guard page == 0 else { return }
    let angles = m.adjusted
    readouts.update(angles)
    scene.update(angles, powered: powered, phase: phase)
  }

  func syncControls() {
    func choose(_ id: String, _ index: Int) {
      if let p = controls[id] as? NSPopUpButton, p.indexOfSelectedItem != index {
        p.selectItem(at: index)
      }
    }
    func title(_ id: String, _ value: String) { (controls[id] as? NSButton)?.title = value }
    if log.epoch != m.epoch {
      log.startSession(m)
      (controls["freeze"] as? NSButton)?.state = .off
      hz = 0
      phase = 0
      lastTick = 0
      demoSlot = -1
      lastTelemetry = nil
    }
    choose("port", ports.firstIndex(of: m.path) ?? 0)
    controls["port"]?.toolTip = m.path
    for key in ["port", "rate", "bits", "stop", "parity", "flow"] {
      controls[key]?.isEnabled = !active
    }
    title("open", m.serial.isOpen ? "关闭串口" : "打开串口")
    controls["open"]?.isEnabled = !m.demo && (!ports.isEmpty || m.serial.isOpen)
    title("demo", m.demo ? "结束演示" : "模拟演示")
    controls["demo"]?.isEnabled = !m.serial.isOpen
    for key in ["mode", "mode2"] { choose(key, ProtocolMode.allCases.firstIndex(of: m.mode) ?? 0) }
    choose("endian", m.mode != .v4 && m.little ? 1 : 0)
    controls["endian"]?.isEnabled = m.mode != .v4
    title("zero", m.offset == Angles() ? "校正" : "撤销校正")
    title("pause", m.paused ? "继续" : "暂停")
    controls["range"]?.isEnabled = !m.auto
    controls["rts"]?.isEnabled = !m.config.rtsCtsFlowControl
    controls["pulse"]?.isEnabled = m.serial.isOpen && !m.path.hasPrefix("/dev/ttys")
    controls["tx"]?.isEnabled = m.serial.isOpen
    syncScene()
    input.placeholderString = hex ? "88 AF 1C …" : "UTF-8 文本"
    needsDisplay = true
  }

  func show(_ next: Int, initial: Bool = false) {
    guard tabs.indices.contains(next), initial || next != page else { return }
    if page == 3 { window?.makeFirstResponder(nil) }
    for key in Set(controls.keys).subtracting(permanent) {
      controls.removeValue(forKey: key)?.removeFromSuperview()
    }
    log.scroll.removeFromSuperview()
    lastTelemetry = nil
    page = next
    scene.view.isHidden = page != 0
    readouts.isHidden = page != 0
    dragging = false
    hover = nil
    switch page {
    case 0:
      for (i, t) in ["斜视", "尾视", "俯视", "复位"].enumerated() {
        button("view\(i)", t, 397 + i * 63, 90, 62)
        controls["view\(i)"]?.appearance = NSAppearance(named: .darkAqua)
      }
      list("shape", ["X 模式", "+ 模式"], scene.arms.eulerAngles.y == 0 ? 1 : 0, 132, 620, 88)
      for (i, n) in [scene.reference, scene.local, scene.grid, scene.disks].enumerated() {
        button("opt\(i)", ["基准轴", "机体轴", "背景", "旋翼"][i], 227 + i * 81, 620, 80, !n.isHidden)
      }
      button("zero", m.offset == Angles() ? "校正" : "撤销校正", 552, 620, 98)
    case 1:
      button("pause", m.paused ? "继续" : "暂停", 136, 90, 80)
      button("clear", "清空曲线", 221, 90, 100)
      button("auto", "自动量程", 354, 90, 96, m.auto)
      list("range", ranges.map { "±\(Int($0))" }, ranges.firstIndex(of: m.range) ?? 1, 450, 90, 110)
      list("limit", limits.map { "\($0) 点" }, limits.firstIndex(of: m.limit) ?? 1, 599, 90, 105)
      button("csv", "导出 CSV", 1096, 90, 108)
      for (i, t) in ["姿态", "九轴", "用户", "全清"].enumerated() {
        button("group\(i)", t, 750 + i * 72, 90, 70)
      }
    case 2:
      list(
        "filter", LogFilter.allCases.map(\.rawValue),
        LogFilter.allCases.firstIndex(of: log.filter) ?? 0, 146, 91, 239)
      button("freeze", "暂停刷新", 407, 91, 115, log.paused)
      button("copyLog", "复制日志", 972, 91, 110)
      button("reset", "统计清零", 1094, 91, 110)
      addSubview(log.scroll)
      log.update(m)
    case 3:
      button("system", "显示系统串口", 1032, 100, 160, showSystem)
      let c = m.config
      list(
        "bits", SerialDataBits.allCases.map(\.displayName), 8 - c.dataBits.rawValue, 155, 180, 130)
      list("stop", ["1", "2"], c.stopBits.rawValue - 1, 315, 180, 130)
      list(
        "parity", SerialParity.allCases.map(\.rawValue),
        SerialParity.allCases.firstIndex(of: c.parity) ?? 0, 475, 180, 130)
      list("flow", ["关闭", "RTS / CTS"], c.rtsCtsFlowControl ? 1 : 0, 635, 180, 145)
      button("dtr", "DTR", 155, 235, 90, c.dtr)
      button("rts", "RTS", 265, 235, 90, c.rts)
      button("pulse", "DTR 复位脉冲", 376, 235, 146)
      button("hex", "HEX", 155, 375, 84, hex)
      install(input, "send", 242, 378, 796, 24)
      button("tx", "发送", 1050, 375, 116)
    default:
      list(
        "mode2", ProtocolMode.allCases.map(\.title), 0, 160, 180, 265)
      list("endian", ["大端", "小端"], m.little ? 1 : 0, 475, 180, 160)
      list("float", ["小端", "大端"], m.bigFloat ? 1 : 0, 680, 180, 160)
      button("tolerate", "允许校验错误帧更新数据（仍计为 ERR）", 160, 249, 400, m.tolerate)
      for i in 0..<3 {
        button(
          "sign\(i)", ["反转 Pitch", "反转 Roll", "反转 Yaw"][i], 160 + i * 190, 385, 180,
          scene.signs[i] < 0)
      }
      list("limit", limits.map { "\($0) 点" }, limits.firstIndex(of: m.limit) ?? 1, 160, 550, 145)
    }
    syncControls()
  }
  func connect() {
    connectionError = ""
    generation += 1
    let token = generation
    if m.serial.isOpen {
      m.serial.close()
      m.restart()
    } else {
      m.restart()
      m.serial.onReceive = { [weak self] bytes in
        let timestamp = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async {
          if self?.generation == token { self?.m.ingest(bytes, at: timestamp) }
        }
      }
      m.serial.onDisconnect = { [weak self] message in
        DispatchQueue.main.async {
          guard let self, self.generation == token else { return }
          self.m.serial.close()
          self.m.restart()
          self.connectionError = message + "，请重接 USB-UART 并重新打开串口"
          self.syncControls()
        }
      }
      do { try m.serial.open(path: m.path, config: m.config) } catch {
        connectionError = error.localizedDescription
      }
    }
    syncControls()
  }
  @objc func action(_ item: NSControl) {
    guard let id = item.identifier?.rawValue else { return }
    let index = (item as? NSPopUpButton)?.indexOfSelectedItem ?? 0
    if let menu = item as? NSPopUpButton, !(0..<menu.numberOfItems).contains(index) { return }
    let on = (item as? NSButton)?.state == .on
    let n = Int(id.filter(\.isNumber)) ?? 0
    switch id {
    case "open":
      connect()
      return
    case "port":
      if ports.indices.contains(index) { m.path = ports[index] }
      connectionError = ""
    case "refresh": scan()
    case "demo":
      guard !m.serial.isOpen else { return }
      connectionError = ""
      m.demo.toggle()
      m.restart()
    case "rate": m.config.baudRate = rates[index]
    case "mode", "mode2":
      m.mode = ProtocolMode.allCases[index]
    case "png", "csv":
      save(id)
      return
    case "shape": scene.arms.eulerAngles.y = index == 0 ? .pi / 4 : 0
    case "zero": m.offset = m.offset == Angles() ? m.angle : Angles()
    case "pause": m.paused.toggle()
    case "clear": m.samples = []
    case "auto": m.auto = on
    case "range": m.range = ranges[index]
    case "limit":
      m.limit = limits[index]
      m.samples = Array(m.samples.suffix(m.limit))
    case "system":
      showSystem = on
      scan()
    case "filter":
      log.filter = LogFilter.allCases[index]
      log.update(m)
    case "freeze":
      log.paused = on
      log.update(m)
    case "copyLog":
      m.note = log.copy()
      needsDisplay = true
      return
    case "reset":
      m.reset()
      log.update(m)
    case "bits": m.config.dataBits = SerialDataBits.allCases[index]
    case "stop": m.config.stopBits = SerialStopBits.allCases[index]
    case "parity": m.config.parity = SerialParity.allCases[index]
    case "flow": m.config.rtsCtsFlowControl = index == 1
    case "dtr", "rts", "pulse":
      if id == "dtr" { m.config.dtr = on }
      if id == "rts" { m.config.rts = on }
      let token = generation
      m.serial.setModemLines(dtr: id == "pulse" ? !m.config.dtr : m.config.dtr, rts: m.config.rts)
      if id == "pulse" {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
          guard let self, self.generation == token else { return }
          self.m.serial.setModemLines(dtr: self.m.config.dtr, rts: self.m.config.rts)
        }
      }
    case "hex": hex = on
    case "send", "tx":
      guard m.serial.isOpen else { return }
      do {
        let data = try hex ? SerialCodec.parseHex(input.stringValue) : Data(input.stringValue.utf8)
        try m.send(data)
      } catch { m.note = error.localizedDescription }
      needsDisplay = true
      return
    case "endian":
      m.little = index == 1
      m.restart()
    case "float":
      m.bigFloat = index == 1
      m.restart()
    case "tolerate":
      m.tolerate = on
      m.restart()
    default:
      if id.hasPrefix("opt") {
        if n == 3 {
          scene.showRotors = on
        } else {
          [scene.reference, scene.local, scene.grid][n].isHidden = !on
        }
      }
      if id.hasPrefix("sign") { scene.signs[n] = on ? -1 : 1 }
      if id.hasPrefix("group") {
        let group = [0..<3, 3..<12, 12..<20, 0..<0][n]
        m.enabled = names.indices.map { group.contains($0) }
      }
      if id.hasPrefix("view") { scene.preset(n) }
    }
    savePreferences()
    syncControls()
  }
  private func drawStatusBar() {
    let stats = NSAttributedString(
      string: "RX  \(m.received) B     TX  \(m.transmitted) B     有效  \(m.valid)     校验错误  \(m.errors)",
      attributes: [
        .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
        .foregroundColor: color(muted),
      ])
    let size = stats.size()
    stats.draw(at: NSPoint(x: 130, y: 698 - size.height / 2))

    let warning = "已开启校验容错  ·  数据可能失真"
    let hint = connectionHint
    let detail = hint.isEmpty ? m.note : hint
    let message = m.tolerate
      ? warning + (detail.isEmpty ? "" : "   ·   " + detail)
      : (detail.isEmpty ? m.config.summary + "   ·   ANO-Mac" : detail)
    let style = NSMutableParagraphStyle()
    style.alignment = .right
    style.lineBreakMode = .byTruncatingTail
    let note = NSAttributedString(
      string: message.components(separatedBy: .newlines).joined(separator: " "),
      attributes: [
        .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
        .foregroundColor: color(m.tolerate ? 0xb54310 : muted), .paragraphStyle: style,
      ])
    let left = 130 + ceil(size.width) + 24
    let height = note.size().height
    note.draw(in: NSRect(x: left, y: 698 - height / 2, width: 1224 - left, height: height))
  }

  override func draw(_ dirtyRect: NSRect) {
    box(0, 0, 1240, 720, pale, 0)
    if needsToDraw(NSRect(x: 0, y: 0, width: 108, height: 720)) {
      box(0, 0, 108, 720, 0x11263d, 0)
      label("ANO", 54, 30, 25, paper, true, true)
      for i in tabs.indices {
        let y = CGFloat(81 + i * 90)
        let c = i == page ? paper : 0xc0d0df
        if i == page { box(9, y, 90, 76, blue) }
        let symbol = [
          "gyroscope", "waveform.path.ecg", "list.bullet.rectangle", "cable.connector",
          "slider.horizontal.3",
        ][i]
        if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: tabs[i])?
          .withSymbolConfiguration(.init(paletteColors: [color(c)]))
        {
          icon.draw(
            in: NSRect(x: 42, y: y + 13, width: 24, height: 24), from: .zero, operation: .sourceOver,
            fraction: 1, respectFlipped: true, hints: nil)
        }
        label(tabs[i], 54, y + 55, 14, c, true)
      }
      label(m.mode == .v4 ? "V4" : "V2.6", 54, 690, 12, 0x8ca6c3, true, true)
    }
    if needsToDraw(NSRect(x: 108, y: 0, width: 1132, height: 62)) {
      box(108, 0, 1132, 62, paper, 0)
      let indicator = m.demo ? 0xd77708 : (m.serial.isOpen ? 0x00876b : muted)
      box(988, 26, 10, 10, indicator, 5)
      label(m.source, 1005, 31, 14, indicator)
      label("\(exportHz ?? hz) Hz", 1165, 31, 16, ink, true, true)
    }
    if needsToDraw(footer) { drawStatusBar() }
    switch page {
    case 0:
      exportImage?.draw(in: viewport, from: .zero, operation: .copy, fraction: 1,
                        respectFlipped: true, hints: nil)
      if needsToDraw(commandArea) {
        box(124, 580, 540, 96)
        label("拖拽旋转视角，滚轮缩放，双击复位", 144, 601, 12, muted)
        label(m.hasActiveMotors ? "已检出电机 · 动力模式" : "未检出电机 · 机架模式", 389, 601, 12, blue)
        label(m.offset == Angles() ? "原始姿态" : "相对姿态", 570, 601, 12, blue)
      }
      if needsToDraw(gaugeArea) { AttitudeGaugesView.scales() }
      if needsToDraw(telemetryArea) { AttitudeGaugesView.telemetry(m) }
      if exporting, let context = NSGraphicsContext.current?.cgContext {
        readouts.graphics.render(in: context)
      }
    case 1: WaveformView.draw(m, hover: exporting ? nil : hover)
    case 2:
      box(124, 78, 1100, 598)
      for (title, x) in [
        ("时间 (s)", 153), ("功能码", 254), ("长度", 333), ("校验", 400), ("解析值  /  原始 HEX", 455),
      ] {
        label(title, CGFloat(x), 143, 13, muted, false, true)
      }
      stroke(.init(x: 146, y: 508), .init(x: 1202, y: 508), 0xd8e2ee)
      label("HEX 监控   ·   最近 128 B", 150, 529, 13, blue)
      let bytes = Array(log.raw)
      for i in stride(from: 0, to: bytes.count, by: 32) {
        label(
          SerialCodec.formatHex(Data(bytes.dropFirst(i).prefix(32))), 150,
          CGFloat(560 + i / 32 * 27), 13, muted, false, true)
      }
    case 3:
      box(124, 78, 1100, 214)
      box(124, 304, 1100, 146)
      box(124, 462, 1100, 214)
      label("串口参数     " + m.config.summary, 155, 114, 18)
      for (i, t) in ["数据位", "停止位", "校验位", "流控"].enumerated() {
        label(t, CGFloat(158 + 160 * i), 159, 13, muted)
      }
      label("手动发送", 155, 341, 18)
      label("USB-UART   /   接线与帧格式速查", 155, 498, 18)
      for (i, t) in [
        "01    CH340  /  CP210x  /  FTDI     TX 接对端 RX，RX 接对端 TX，共地并确认逻辑电平一致。",
        "02    关闭其他串口程序，双方使用相同波特率与数据格式。常用设置为 115200 8N1、无流控。",
        "03    ANO V2.6     88  |  FUN  |  LEN  |  DATA  |  SUM      AF 姿态与传感器     AE 遥控与动力     A1 用户通道",
        "04    ANO V4         AA AA  |  FUN  |  LEN  |  DATA  |  SUM      01 姿态     02 传感器     03 遥控     05 电源     06 电机     F1 用户通道",
      ].enumerated() { label(t, 155, CGFloat(536 + i * 35), 14, muted) }
    default:
      box(124, 78, 1100, 222)
      box(124, 312, 1100, 138)
      box(124, 462, 1100, 214)
      label("协议解码", 160, 116, 18)
      label("协议模式", 160, 158)
      label(m.mode == .v4 ? "V4 整数 · 固定" : "AF / AE 整数", 476, 158)
      label("A1 / F1 浮点", 680, 158)
      label("3D 坐标方向", 160, 349, 18)
      label("波形采样窗口", 160, 510, 18)
      label("校正只影响模型与仪表。波形和 CSV 保留解码后的原始值。切换协议会重置会话数据。", 160, 625, 14, muted)
    }
  }
  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    if p.x < 108 && p.y >= 81 && p.y < 531 {
      show(Int((p.y - 81) / 90))
    } else if page == 1, let channel = WaveformView.hit(p) {
      m.enabled[channel].toggle()
      savePreferences()
      needsDisplay = true
    }
    dragging = page == 0 && viewport.contains(p)
    if dragging && event.clickCount == 2 {
      scene.preset(3)
      syncScene()
    }
  }
  override func mouseUp(with event: NSEvent) { dragging = false }
  override func mouseDragged(with event: NSEvent) {
    if dragging {
      scene.azimuth -= event.deltaX * 0.01
      let limit = QuadSceneView.elevationLimit
      scene.elevation = min(limit, max(-limit, scene.elevation + event.deltaY * 0.01))
      syncScene()
    }
  }
  override func scrollWheel(with event: NSEvent) {
    if page == 0 && viewport.contains(convert(event.locationInWindow, from: nil)) {
      scene.distance = max(
        4.8,
        min(
          13,
          scene.distance - event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.035 : 0.35))
      )
      syncScene()
    } else {
      super.scrollWheel(with: event)
    }
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
    addTrackingArea(
      NSTrackingArea(
        rect: WaveformView.plot,
        options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow], owner: self,
        userInfo: nil))
  }
  override func mouseMoved(with event: NSEvent) {
    guard page == 1 else { return }
    let p = convert(event.locationInWindow, from: nil)
    hover = WaveformView.plot.contains(p) ? p : nil
    needsDisplay = true
  }
  override func mouseExited(with event: NSEvent) {
    guard page == 1 else { return }
    hover = nil
    needsDisplay = true
  }
  func snapshot(_ url: URL) throws {
    let previousHz = exportHz
    exportHz = previousHz ?? hz
    exporting = true
    if page == 0 {
      syncScene()
      exportImage = scene.snapshot()
      scene.view.isHidden = true
      readouts.isHidden = true
    }
    defer {
      exportImage = nil
      scene.view.isHidden = page != 0
      readouts.isHidden = page != 0
      needsDisplay = true
      exporting = false
      exportHz = previousHz
    }
    needsDisplay = true
    displayIfNeeded()
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 2480, pixelsHigh: 1440, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)
    else { throw CocoaError(.fileWriteUnknown) }
    rep.size = bounds.size
    cacheDisplay(in: bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else {
      throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: url, options: .atomic)
  }
  func save(_ kind: String) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "ANO-Mac-" + tabs[page] + "." + kind
    panel.allowedContentTypes = [kind == "png" ? .png : .commaSeparatedText]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      if kind == "png" {
        try snapshot(url)
      } else {
        try m.csv.write(to: url, atomically: true, encoding: .utf8)
      }
      m.note = "已保存 " + url.lastPathComponent
    } catch { m.note = error.localizedDescription }
    needsDisplay = true
  }
  func tick() {
    let t = m.now
    if !m.serial.isOpen && (t < refreshTime || t - refreshTime >= 0.5) {
      scan()
      refreshTime = t
    }
    // Keep the demo at 20 samples/s independently of the viewport.
    let slot = Int(t * 20)
    if m.demo && capture == nil && slot != demoSlot {
      m.simulate(at: t)
      demoSlot = slot
    }
    if lastTick < 2 && t >= 2 && m.serial.isOpen && m.received == 0 { needsDisplay = true }
    let rate = m.frequency(at: t)
    let changed = lastRevision != m.logRevision || lastBytes != m.received || hz != rate
    if hz != rate { setNeedsDisplay(rateArea) }
    hz = rate
    if page == 2 && (lastLogRefresh > t || t - lastLogRefresh >= 0.1) {
      if !log.paused && log.raw != m.raw { needsDisplay = true }
      log.update(m)
      lastLogRefresh = t
    }
    let spinning = page == 0 && hz > 0 && capture == nil && m.hasActiveMotors && scene.showRotors
    if spinning, let pwm = m.motors {
      let speed = 1 + min(2, Double(pwm.reduce(0, +)) / 4000)
      phase = (phase + speed * min(0.1, max(0, t - lastTick))).truncatingRemainder(dividingBy: 2 * .pi)
    }
    if changed || spinning { syncScene() }
    lastTick = t
    if changed {
      lastRevision = m.logRevision
      lastBytes = m.received
      if page == 0 {
        footerPending = true
        let current = Telemetry(m)
        if current != lastTelemetry {
          setNeedsDisplay(telemetryArea)
          if lastTelemetry?.motors != current.motors { setNeedsDisplay(commandArea) }
          lastTelemetry = current
        }
      } else {
        needsDisplay = true
      }
    }
    // Counters share a 2 Hz footer. Pose and gauges still track every AF update.
    if footerPending && (lastFooterTime > t || t - lastFooterTime >= 0.45) {
      setNeedsDisplay(footer)
      lastFooterTime = t
      footerPending = false
    }
    guard let capture, !captureStarted else { return }
    if m.demo {
      guard !m.serial.isOpen else { exit(10) }
      let count = 232
      for i in 0..<count { m.simulate(at: Double(i) / 20) }
      hz = m.frequency(at: Double(count - 1) / 20)
      guard m.valid == count * (m.mode == .v4 ? 6 : 3), m.errors == 0,
        m.samples.last?.data.allSatisfy(\.isFinite) == true
      else { exit(11) }
    } else {
      if t > 45 {
        print(m.path, m.source, m.angle, m.valid, m.errors, m.received, m.note)
        exit(7)
      }
      guard t >= 7.9, m.valid >= 150, m.errors == 0, m.source == "PTY 回环", hz > 0
      else { return }
      if m.mode == .v4 {
        guard m.valid >= 900, m.hasActiveMotors, m.voltage == 11.78,
          m.remote?.first == 1420, m.raw.count == 128,
          m.angle == Angles(pitch: -24.77, roll: 16.62, yaw: 32),
          m.samples.last?.data.allSatisfy(\.isFinite) == true
        else { return }
      } else {
        guard m.sensors.allSatisfy({ $0 == 0 }), m.remote == nil, m.motors == nil, m.voltage == nil,
          m.angle == Angles(pitch: -24.77, roll: 16.62)
        else { return }
      }
    }
    captureStarted = true
    exportHz = hz
    let dir = URL(fileURLWithPath: capture)
    let prefix = m.demo ? "demo" : "screenshot"
    do {
      print(m.source, m.angle, m.valid, "valid", m.errors, "errors", m.received, "bytes", hz, "Hz")
      if m.hasActiveMotors {
        try snapshot(dir.appendingPathComponent(prefix + "-status.png"))
        show(1)
        m.enabled = names.indices.map { [0, 1, 2, 12, 14, 16].contains($0) }
        try snapshot(dir.appendingPathComponent(prefix + "-waveform.png"))
        show(2)
        try snapshot(dir.appendingPathComponent(prefix + "-inspector.png"))
      } else {
        try snapshot(dir.appendingPathComponent(prefix + "-frame.png"))
      }
      NSApp.terminate(nil)
    } catch {
      print(error)
      exit(8)
    }
  }
}

#if !ANO_GUI_TEST
  @main
#endif
final class ANOApp: NSObject, NSApplicationDelegate {
  let view = Dashboard(frame: NSRect(x: 0, y: 0, width: 1240, height: 720))
  var window: NSWindow!
  static func main() {
    let app = NSApplication.shared
    let delegate = ANOApp()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
  }
  @objc func savePNG() { view.save("png") }
  @objc func selectTab(_ sender: NSMenuItem) {
    view.show(sender.tag)
  }
  @objc func command(_ item: NSMenuItem) {
    guard let id = item.representedObject as? String else { return }
    switch id {
    case "csv": view.save("csv")
    case "reset":
      if view.page == 1 {
        view.m.samples.removeAll()
      } else {
        view.m.reset()
        view.log.update(view.m)
      }
      view.needsDisplay = true
    default: (view.controls[id] as? NSButton)?.performClick(nil)
    }
  }
  func applicationDidFinishLaunching(_ note: Notification) {
    let menu = NSMenu()
    func submenu(_ title: String) -> NSMenu {
      let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
      let child = NSMenu(title: title)
      item.submenu = child
      return child
    }
    let app = submenu("ANO-Mac")
    app.addItem(
      withTitle: "退出 ANO-Mac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    app.addItem(
      withTitle: "隐藏 ANO-Mac", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    let file = submenu("文件")
    func shortcut(_ title: String, _ key: String, _ id: String, _ shift: Bool = false) {
      let item = file.addItem(withTitle: title, action: #selector(command(_:)), keyEquivalent: key)
      item.keyEquivalentModifierMask = shift ? [.shift, .command] : [.command]
      item.target = self
      item.representedObject = id
    }
    shortcut("打开 / 关闭串口", "o", "open", true)
    shortcut("刷新串口", "r", "refresh")
    shortcut("模拟演示", "d", "demo")
    shortcut("清空曲线或统计", "k", "reset")
    shortcut("导出 CSV", "e", "csv")
    let save = file.addItem(withTitle: "保存截图", action: #selector(savePNG), keyEquivalent: "s")
    save.keyEquivalentModifierMask = [.command, .shift]
    save.target = self
    file.addItem(
      withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let edit = submenu("编辑")
    for (t, k, a) in [
      ("拷贝", "c", "copy:"), ("剪切", "x", "cut:"), ("粘贴", "v", "paste:"), ("全选", "a", "selectAll:"),
    ] {
      edit.addItem(withTitle: t, action: NSSelectorFromString(a), keyEquivalent: k)
    }
    let pages = submenu("视图")
    for (i, t) in tabs.enumerated() {
      let item = pages.addItem(
        withTitle: t, action: #selector(selectTab(_:)), keyEquivalent: String(i + 1))
      item.tag = i
      item.target = self
    }
    let windows = submenu("窗口")
    windows.addItem(
      withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    NSApp.windowsMenu = windows
    NSApp.mainMenu = menu
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, event.window === self.window, event.keyCode == 49,
        event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
        !((self.window.firstResponder as? NSTextView)?.isEditable ?? false),
        let button = self.view.controls[self.view.page == 1 ? "pause" : "freeze"] as? NSButton
      else { return event }
      if !event.isARepeat { button.performClick(nil) }
      return nil
    }
    NSApp.activate(ignoringOtherApps: true)
    window = NSWindow(
      contentRect: view.frame, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered,
      defer: false)
    window.title = "ANO-Mac   ·   四轴姿态监视器"
    window.appearance = NSAppearance(named: .aqua)
    window.contentView = view
    window.isReleasedWhenClosed = false
    view.scene.arms.eulerAngles.y = .pi / 4
    func arg(_ key: String) -> String? {
      let args = CommandLine.arguments
      guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
      return args[i + 1]
    }
    window.acceptsMouseMovedEvents = true
    view.usePrefs = !CommandLine.arguments.contains {
      ["--port", "--capture", "--no-prefs"].contains($0)
    }
    view.loadPreferences()
    if let mode = arg("--mode").flatMap(ProtocolMode.init(rawValue:)) { view.m.mode = mode }
    view.capture = arg("--capture")
    if view.capture != nil && arg("--port") == nil && !CommandLine.arguments.contains("--demo") {
      exit(2)
    }
    if let path = arg("--port"),
      path.range(of: "^/dev/(ttys[0-9]+|cu\\.[A-Za-z0-9_.-]+)$", options: .regularExpression) != nil
    {
      view.manual = path
      view.m.path = path
    } else if arg("--port") != nil {
      fputs("Expected a /dev/cu.* or /dev/ttysNNN device\n", stderr)
      exit(2)
    } else if CommandLine.arguments.contains("--demo") {
      view.m.demo = true
      view.m.restart()
    }
    view.buildToolbar()
    window.center()
    window.makeKeyAndOrderFront(nil)
    if !view.manual.isEmpty { view.connect() }
    let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.view.tick() }
    RunLoop.main.add(timer, forMode: .common)
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationWillTerminate(_ note: Notification) { view.m.serial.close() }
}
