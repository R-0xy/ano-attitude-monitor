import AppKit
import SceneKit

// Use a logged-in desktop for these AppKit checks, just like --capture.
@main struct DashboardTests {
  static func checkPorts(_ view: Dashboard) {
    view.updatePorts([], stLink: true)
    precondition(view.connectionHint.contains("ST-Link") && view.connectionHint.contains("USB-UART"))
    view.m.demo = true
    precondition(view.connectionHint.isEmpty)
    view.m.demo = false
    view.updatePorts([], stLink: false)
    precondition(view.connectionHint.contains("未检测到"))
    let a = "/dev/cu.usbserial-1", b = "/dev/cu.usbmodem2"
    let ports = SerialPortDiscovery.resolvedPorts([a, b], ioKitUSBFlags: [a: false, b: false])
    view.updatePorts([ports[0]], stLink: false)
    precondition(view.m.path == a && view.connectionHint.isEmpty)
    view.updatePorts(ports, stLink: false)
    view.updatePorts(ports, stLink: false)
    let popup = view.controls["port"] as! NSPopUpButton
    precondition(view.ports == [b, a] && view.m.path == b && popup.indexOfSelectedItem == 0)
    popup.selectItem(at: 1)
    view.action(popup)
    view.updatePorts(ports, stLink: false)
    precondition(view.m.path == a)
    view.updatePorts([], stLink: true)
    precondition(view.m.path.isEmpty && view.controls["open"]?.isEnabled == false)
    view.m.path = "/dev/cu.ano-test-missing-" + UUID().uuidString
    view.connect()
    precondition(view.connectionHint.contains("找不到串口"))
    view.updatePorts(ports, stLink: false)
    precondition(view.connectionHint.isEmpty && view.m.path == a)
    view.updatePorts([], stLink: false)
    print("PASS no-VCP guidance, demo, hotplug selection, manual selection and open failure recovery")
  }

  static func checkQuad(_ view: Dashboard) {
    let quad = view.scene
    precondition(quad.body.name == "Body_Core" && quad.arms.name == "Frame_Arms")
    precondition(quad.arms.parent === quad.body && quad.disks.parent === quad.arms)
    precondition(quad.blades.count == 4)
    var triangles = 0
    quad.body.enumerateChildNodes { node, _ in
      if let geometry = node.geometry, node.name != nil {
        precondition(geometry.firstMaterial?.lightingModel == .physicallyBased)
        triangles += geometry.elements.reduce(0) { $0 + $1.primitiveCount }
      }
    }
    precondition((6000...13000).contains(triangles))
    precondition(quad.view.hitTest(.init(x: 200, y: 200)) == nil)
    precondition(quad.view.frame == view.viewport && quad.view.renderingAPI == .metal)
    precondition(!quad.view.rendersContinuously && !quad.view.allowsCameraControl)
    precondition(quad.view.antialiasingMode == .multisampling4X && !quad.view.autoenablesDefaultLighting)
    precondition(quad.motorsNode.parent === quad.arms && quad.motorsNode.name == "Motors")
    let model = view.m
    let toggle = view.controls["opt3"] as! NSButton
    func inject(_ code: UInt8, _ payload: [UInt8]) {
      let prefix: [UInt8] = code == 6 ? [0xaa, 0xaa] : [0x88]
      let b = prefix + [code, UInt8(payload.count)] + payload
      model.ingest(Data(b + [b.reduce(0, &+)]))
      view.tick()
    }
    func expect(_ powered: Bool) {
      precondition(model.hasActiveMotors == powered && toggle.isEnabled == powered)
      precondition(quad.motorsNode.isHidden == !powered)
      precondition(quad.disks.isHidden == !(powered && quad.showRotors))
      precondition((toggle.state == .on) == !quad.disks.isHidden)
    }
    let zeros = [UInt8](repeating: 0, count: 28)
    inject(0xaf, zeros)
    precondition(model.hasAF && model.motors == nil)
    expect(false)
    inject(0xae, zeros)
    expect(false)
    var ae = zeros
    ae[19] = 1
    inject(0xae, ae)
    expect(true)
    inject(0xae, zeros)
    expect(false)
    model.mode = .v4
    inject(6, [0,0,0,0,0,0,0,1])
    expect(true)
    toggle.state = .off
    view.action(toggle)
    expect(true)
    precondition(!quad.motorsNode.isHidden && quad.disks.isHidden)
    view.usePrefs = true
    view.savePreferences()
    quad.showRotors = true
    view.loadPreferences()
    precondition(!quad.showRotors)
    view.usePrefs = false
    model.restart()
    view.syncControls()
    expect(false)
    inject(6, [0,1,0,0,0,0,0,0])
    expect(true)
    precondition(quad.disks.isHidden)
    let shape = view.controls["shape"] as! NSPopUpButton
    for idx in [0, 1, 0] {
      shape.selectItem(at: idx)
      view.action(shape)
      precondition(abs(quad.arms.eulerAngles.y - (idx == 0 ? .pi/4 : 0)) < 1e-5)
    }
    for (i, node) in [quad.reference, quad.local, quad.grid, quad.disks].enumerated() {
      let toggle = view.controls["opt\(i)"] as! NSButton
      for state: NSControl.StateValue in [.off, .on] {
        toggle.state = state
        view.action(toggle)
        precondition(node.isHidden == (state == .off))
      }
    }
    let angles = Angles(pitch: 12, roll: -27)
    precondition(quad.update(angles, powered: true, phase: 0))
    precondition(!quad.update(angles, powered: true, phase: 0))
    let initial = quad.blades.map(\.simdWorldPosition)
    let rotations = quad.blades.map { $0.eulerAngles.y }
    precondition(quad.update(angles, powered: true, phase: 0.1))
    for (i, blade) in quad.blades.enumerated() {
      precondition(blade.name == "Prop_\(i)" && blade.parent === quad.disks)
      precondition(blade.childNode(withName: "Sweep", recursively: false)?.geometry != nil)
      precondition(abs(hypot(blade.position.x, blade.position.z) - 1.83) < 1e-4)
      precondition(simd_distance(initial[i], blade.simdWorldPosition) < 1e-5)
      precondition(abs(blade.eulerAngles.y - rotations[i] - (i % 2 == 0 ? 0.1 : -0.1)) < 1e-5)
    }
    let fallback = QuadSceneView(modelURL: nil)
    precondition(fallback.blades.count == 4 && fallback.body.name == nil)
    fallback.update(angles, powered: false, phase: 0)
    precondition(fallback.motorsNode.isHidden && fallback.disks.isHidden)
    model.mode = .initial
    view.syncControls()
    expect(false)
    view.show(1)
    precondition(quad.view.isHidden)
    view.show(0)
    precondition(!quad.view.isHidden)
    print("PASS Metal viewport, AF frame only, AE/06 power, zero PWM, rotor preference and reset")
    print("PASS USDZ \(triangles) triangles, PBR, X/+, visibility, pivots, spin, cache and fallback")
  }

  static func main() {
    _ = NSApplication.shared
    let view = Dashboard(frame: NSRect(x: 0, y: 0, width: 1240, height: 720))
    let window = NSWindow(
      contentRect: view.bounds, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = view
    let domain = "ANO.test." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: domain) else { fatalError("preferences suite") }
    defer { defaults.removePersistentDomain(forName: domain) }
    view.defaults = defaults
    let initialChannels = view.m.enabled
    let selectionMask = names.indices.map { $0.isMultiple(of: 3) || $0 == 19 }
    view.m.enabled = selectionMask
    view.m.mode = .pry
    view.m.config.baudRate = 500000
    view.m.little = true
    view.scene.signs = [-1, 1, -1]
    view.savePreferences()
    view.m.enabled = initialChannels
    view.m.mode = .rpy
    view.m.config.baudRate = 115200
    view.m.little = false
    view.scene.signs = [1, 1, 1]
    view.usePrefs = false
    view.savePreferences()
    view.loadPreferences()
    precondition(view.m.enabled == initialChannels)
    precondition(view.m.mode == .rpy && view.m.config.baudRate == 115200)
    view.usePrefs = true
    view.loadPreferences()
    precondition(view.m.enabled == selectionMask)
    var settings = defaults.dictionary(forKey: "monitorSettings") ?? [:]
    for malformed in [[], [true], Array(repeating: false, count: 21)] {
      settings["enabled"] = malformed
      defaults.set(settings, forKey: "monitorSettings")
      view.loadPreferences()
      precondition(view.m.enabled == selectionMask)
    }
    precondition(view.m.mode == .pry && view.m.config.baudRate == 500000 && view.m.little)
    precondition(view.scene.signs == [-1, 1, -1])
    view.usePrefs = false
    view.m.mode = .initial
    view.buildToolbar()
    checkQuad(view)
    checkPorts(view)
    let port = view.controls["port"]
    view.show(3)
    view.input.stringValue = "41 42"
    window.makeFirstResponder(view.input)
    let editor = window.firstResponder
    view.manual = "/dev/ttys123"
    view.scan()
    precondition(view.input.stringValue == "41 42" && window.firstResponder === editor)
    let m = view.m
    precondition(m.mode == .rpy)
    m.demo = true
    m.mode = .v4
    view.syncControls()
    for i in 0..<60 { m.simulate(at: Double(i) / 20) }
    view.show(2)
    let log = view.log
    let clip = log.scroll.contentView
    let text = log.text
    text.scroll(NSPoint(x: 0, y: 255))
    let oldY = clip.bounds.minY
    precondition(oldY > 0)
    text.setSelectedRange(NSRange(location: 1000, length: 8))
    let selection = (text.string as NSString).substring(with: text.selectedRange())
    m.simulate(at: 3)
    log.update(m)
    precondition(abs(clip.bounds.minY - oldY - 306) < 1)
    precondition((text.string as NSString).substring(with: text.selectedRange()) == selection)
    let oldText = text.string
    log.paused = true
    m.simulate(at: 3.05)
    log.update(m)
    precondition(text.string == oldText && m.valid == 372)
    log.paused = false
    log.filter = .user
    log.update(m)
    precondition(text.string.contains("0xF1") && !text.string.contains("0x01"))
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    precondition(log.copy(to: board) == "已复制日志到剪贴板")
    precondition(board.string(forType: .string) == text.string)
    let changeCount = board.changeCount
    log.filter = .errors
    log.update(m)
    precondition(text.string.isEmpty)
    precondition(log.copy(to: board) == "日志为空" && board.changeCount == changeCount)
    guard let copy = view.controls["copyLog"] else { fatalError("copy control") }
    view.needsDisplay = false
    view.action(copy)
    precondition(m.note == "日志为空" && view.needsDisplay)
    log.paused = true
    m.demo = false
    m.restart()
    view.syncControls()
    precondition(!log.paused && log.raw.isEmpty && text.string.isEmpty)
    view.show(1)
    precondition(names.count == 20)
    precondition(WaveformView.pillValue(-1.1082, channel: 16) == "-1.11")
    precondition(WaveformView.pillValue(-4.0112, channel: 17) == "-4.01")
    precondition(WaveformView.pillValue(123.456, channel: 19) == "123.5")
    precondition(WaveformView.pillValue(.nan, channel: 12) == "—")
    for value in [0, 0.01, 99.999, 100, 9999.99, 10000, 1e-12, 1e-5,
                  Double(Float.leastNonzeroMagnitude), Double(Float.greatestFiniteMagnitude)] {
      for v in [value, -value] {
        precondition(WaveformView.pillValue(v, channel: 12).count <= 7)
      }
    }
    view.usePrefs = true
    var expected = m.enabled
    for i in names.indices {
      let rect = WaveformView.pill(i)
      precondition(WaveformView.hit(.init(x: rect.midX, y: rect.midY)) == i)
      for j in 0..<i { precondition(!rect.intersects(WaveformView.pill(j))) }
      let point = view.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
      guard let click = NSEvent.mouseEvent(
        with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
      else { fatalError("pill click") }
      view.mouseDown(with: click)
      expected[i].toggle()
      precondition(m.enabled == expected)
      m.enabled = initialChannels
      view.loadPreferences()
      precondition(m.enabled == expected)
    }
    view.usePrefs = false
    view.show(4)
    precondition(view.controls["port"] === port)
    view.show(0)
    view.scene.distance = 13
    view.scene.preset(2)
    precondition(view.scene.elevation == 1.45)
    view.scene.preset(3)
    precondition(view.scene.distance == 8)
    print(
      "PASS AppKit preferences, port rescan, edit focus, scroll anchor, selection, pause, filter, log copy, session isolation, 20 pill clicks and restores, compact values, presets"
    )
  }
}
