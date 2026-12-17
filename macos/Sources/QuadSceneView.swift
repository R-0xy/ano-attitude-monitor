import Metal
import SceneKit

// Keep orbit, zoom and double-click handling in Dashboard.
final class MetalViewport: SCNView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// Use the same SceneKit scene for the live preview and supersampled PNG export.
final class QuadSceneView {
  static let elevationLimit = 1.45
  let view = MetalViewport(frame: .zero, options: [
    SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue
  ])
  let motorsNode: SCNNode
  var showRotors = true
  let scene = SCNScene(), camera = SCNNode(), body: SCNNode, arms: SCNNode
  let grid = SCNNode(), reference = SCNNode(), local = SCNNode(), disks = SCNNode()
  var azimuth = 0.14, elevation = 1.00
  var distance = 8.0
  var blades = [SCNNode]()
  func preset(_ i: Int) {
    azimuth = i == 1 || i == 2 ? 0 : 0.14
    elevation = i == 2 ? Self.elevationLimit : (i == 1 ? 0.10 : 1.00)
    if i == 3 { distance = 8 }
  }
  var signs = [1.0, 1.0, 1.0]
  private var previous = [Double]()

  @discardableResult
  func add(
    _ geometry: SCNGeometry, _ parent: SCNNode, _ xyz: SCNVector3, _ rgb: Int, _ flat: Bool = false
  ) -> SCNNode {
    let node = SCNNode(geometry: geometry)
    node.position = xyz
    let material = SCNMaterial()
    material.diffuse.contents = color(rgb)
    material.lightingModel = flat ? .constant : .blinn
    material.specular.contents = NSColor(white: 0.35, alpha: 1)
    geometry.materials = [material]
    parent.addChildNode(node)
    return node
  }
  func axis(_ parent: SCNNode, _ length: CGFloat, _ width: CGFloat, _ colors: [Int]) {
    for i in 0..<3 {
      let a = SCNNode()
      parent.addChildNode(a)
      if i == 0 { a.eulerAngles.z = -.pi / 2 }
      if i == 2 { a.eulerAngles.x = -.pi / 2 }
      add(
        SCNCylinder(radius: width, height: length * 1.5), a, SCNVector3(0, length * 0.25, 0),
        colors[i], true)
      add(
        SCNCone(topRadius: 0, bottomRadius: width * 3.6, height: 0.19), a, SCNVector3(0, length, 0),
        colors[i], true)
    }
  }
  static var modelURL: URL? {
    if let url = Bundle.main.url(forResource: "QuadModel", withExtension: "usdz") { return url }
    guard Bundle.main.bundleURL.pathExtension != "app" else { return nil }
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    return [cwd, Bundle.main.bundleURL, Bundle.main.bundleURL.deletingLastPathComponent()]
      .map { $0.appendingPathComponent("../assets/QuadModel.usdz") }
      .first { FileManager.default.fileExists(atPath: $0.path) }
  }

  private static func load(_ url: URL?) -> (SCNNode, SCNNode, SCNNode, [SCNNode])? {
    guard let url, let asset = try? SCNScene(url: url),
      let core = asset.rootNode.childNode(withName: "Body_Core", recursively: true),
      let frame = core.childNode(withName: "Frame_Arms", recursively: false),
      let motors = frame.childNode(withName: "Motors", recursively: false),
      motors.childNodes.contains(where: { $0.geometry != nil }),
      core.childNodes.contains(where: { $0.geometry != nil }),
      frame.childNodes.contains(where: { $0.geometry != nil })
    else { return nil }
    var props = [SCNNode]()
    for i in 0..<4 {
      guard let prop = frame.childNode(withName: "Prop_\(i)", recursively: false),
        prop.childNode(withName: "Airfoil", recursively: false)?.geometry != nil
      else { return nil }
      for child in prop.childNodes where child.name == "Sweep" || child.name == "Rim" {
        child.renderingOrder = child.name == "Rim" ? 2 : 1
        child.geometry?.firstMaterial?.writesToDepthBuffer = false
        child.geometry?.firstMaterial?.isDoubleSided = true
      }
      props.append(prop)
    }
    return (core, frame, motors, props)
  }

  init(modelURL: URL? = QuadSceneView.modelURL) {
    if let (core, frame, motors, props) = Self.load(modelURL) {
      body = core
      arms = frame
      motorsNode = motors
      blades = props
    } else {
      body = SCNNode()
      arms = SCNNode()
      body.addChildNode(arms)
      motorsNode = SCNNode()
      arms.addChildNode(motorsNode)
    }
    let root = scene.rootNode
    scene.background.contents = color(0x0b1728)
    for node in [camera, body, grid, reference] { root.addChildNode(node) }
    body.addChildNode(local)
    arms.addChildNode(disks)
    for blade in blades { disks.addChildNode(blade) }
    camera.camera = SCNCamera()
    camera.camera?.fieldOfView = 46
    view.scene = scene
    view.pointOfView = camera
    view.antialiasingMode = .multisampling4X
    view.autoenablesDefaultLighting = false
    view.allowsCameraControl = false
    view.rendersContinuously = false
    view.preferredFramesPerSecond = 30
    scene.isPaused = true  // All transforms are driven explicitly, including rotor phase.
    motorsNode.isHidden = true
    disks.isHidden = true
    // Broad key, cool fill and rear rim stay fixed as the aircraft rotates.
    func light(_ position: SCNVector3, _ intensity: CGFloat, _ rgb: Int, ambient: Bool = false) {
      let node = SCNNode()
      let lamp = SCNLight()
      lamp.type = ambient ? .ambient : .directional
      lamp.intensity = intensity
      lamp.color = color(rgb)
      node.light = lamp
      node.position = position
      if !ambient { node.look(at: SCNVector3Zero) }
      root.addChildNode(node)
    }
    light(SCNVector3(-4, 7, 3), 900, 0xfff4e6)
    light(SCNVector3(5, 2, 3), 510, 0xbadfff)
    light(SCNVector3(1, 3, -5), 880, 0xc3eaff)
    light(SCNVector3Zero, 365, 0xe1ecff, ambient: true)
    var gridMaterials = [Int: SCNMaterial]()
    for i in -10...10 {
      let p = CGFloat(i) * 0.5
      let d: CGFloat = i == 0 ? 0.016 : 0.008
      func line(_ pos: SCNVector3, _ size: SCNVector3, _ rgb: Int) {
        let geometry = SCNBox(width: size.x, height: size.y, length: size.z, chamferRadius: 0)
        add(geometry, grid, pos, rgb, true)
        if let material = gridMaterials[rgb] {
          geometry.materials = [material]
        } else {
          gridMaterials[rgb] = geometry.firstMaterial
        }
      }
      line(SCNVector3(p, -2.1, 0), SCNVector3(d, d, 10), 0x18465f)
      line(SCNVector3(0, -2.1, p), SCNVector3(10, d, d), 0x18465f)
      line(SCNVector3(p, 2.9, -5), SCNVector3(d, 10, d), 0x35465a)
      line(SCNVector3(0, p + 2.9, -5), SCNVector3(10, d, d), 0x35465a)
      line(SCNVector3(-5, 2.9, p), SCNVector3(d, 10, d), 0x77492b)
      line(SCNVector3(-5, p + 2.9, 0), SCNVector3(d, d, 10), 0x77492b)
    }
    axis(reference, 2.55, 0.009, [0xff8599, 0x8be8ba, 0x81cfff])
    axis(local, 2.15, 0.019, [0xff334b, 0x2ded84, 0x358bff])
    // Batch the static reference lines once, outside the telemetry loop.
    let lines = grid.flattenedClone()
    grid.childNodes.forEach { $0.removeFromParentNode() }
    grid.addChildNode(lines)
    if blades.isEmpty { buildFallback() }
  }

  private func buildFallback() {
    add(
      SCNBox(width: 0.94, height: 0.35, length: 1.15, chamferRadius: 0.14), body, SCNVector3Zero,
      0xd8273a)
    add(
      SCNBox(width: 0.75, height: 0.09, length: 0.87, chamferRadius: 0.045), body,
      SCNVector3(0, 0.19, 0), 0xff4954)
    // Nose chevron stays attached to the fuselage in both arm configurations.
    for side: CGFloat in [-1, 1] {
      let stripe = add(
        SCNBox(width: 0.095, height: 0.038, length: 0.37, chamferRadius: 0.018), body,
        SCNVector3(side * 0.115, 0.26, -0.20), 0xffffff, true)
      stripe.eulerAngles.y = side * 0.7
    }
    add(
      SCNBox(width: 0.10, height: 0.04, length: 0.38, chamferRadius: 0.018), body,
      SCNVector3(0, 0.26, 0.04), 0x64faff, true)
    for i in 0..<4 {
      let arm = SCNNode()
      let prop = SCNNode()
      arms.addChildNode(arm)
      disks.addChildNode(prop)
      arm.eulerAngles.y = CGFloat(i) * CGFloat.pi / 2
      prop.eulerAngles.y = arm.eulerAngles.y
      let tint = i == 0 || i == 3 ? 0x0cc9dd : 0xff9835
      add(
        SCNBox(width: 0.23, height: 0.17, length: 1.8, chamferRadius: 0.05), arm,
        SCNVector3(0, 0, -0.94), tint)
      add(SCNCylinder(radius: 0.23, height: 0.14), arm, SCNVector3(0, 0, -1.82), tint)
      let mount = SCNNode()
      motorsNode.addChildNode(mount)
      mount.eulerAngles.y = arm.eulerAngles.y
      let motor = add(
        SCNCylinder(radius: 0.22, height: 0.44), mount, SCNVector3(0, 0, -1.82), 0x354966)
      motor.geometry?.firstMaterial?.specular.contents = NSColor.white
      motor.geometry?.firstMaterial?.shininess = 0.72
      for y: CGFloat in [-0.17, -0.11, 0.18] {
        add(SCNTorus(ringRadius: 0.218, pipeRadius: 0.015), mount, SCNVector3(0, y, -1.82), 0xa9c6df)
      }
      let lamp = i == 0 || i == 3 ? 0x4cffff : 0xff3048
      add(SCNSphere(radius: 0.092), arm, SCNVector3(0, 0.10, -1.37), lamp, true)
      add(SCNCylinder(radius: 0.226, height: 0.12), mount, SCNVector3(0, 0.08, -1.82), tint)
      add(SCNCylinder(radius: 0.09, height: 0.19), mount, SCNVector3(0, 0.26, -1.82), 0xd2deed)
      let disk = add(
        SCNCylinder(radius: 0.88, height: 0.015), prop, SCNVector3(0, 0.28, -1.82), tint, true)
      disk.opacity = 0.26
      add(SCNTorus(ringRadius: 0.88, pipeRadius: 0.012), prop, disk.position, tint, true)
      let blade = add(
        SCNBox(width: 1.66, height: 0.035, length: 0.125, chamferRadius: 0.017), prop,
        disk.position, 0xd2e5fa)
      blades.append(blade)
    }
  }
  @discardableResult
  func update(_ angles: Angles, powered: Bool, phase: Double) -> Bool {
    let spin = powered && showRotors
    var key = [spin ? phase : 0, distance, azimuth, elevation, arms.eulerAngles.y]
    key += angles.values + signs
    key += [grid, reference, local].map { $0.isHidden ? 0.0 : 1.0 }
    key += [powered ? 1 : 0, spin ? 1 : 0]
    guard key != previous else { return false }
    let cameraMoved = previous.isEmpty || key[1...3] != previous[1...3]
    previous = key
    SCNTransaction.begin()
    SCNTransaction.disableActions = true
    motorsNode.isHidden = !powered
    disks.isHidden = !spin
    if cameraMoved {
      camera.position = SCNVector3(
        distance * cos(elevation) * sin(azimuth), distance * sin(elevation),
        distance * cos(elevation) * cos(azimuth))
      camera.look(at: SCNVector3Zero)
    }
    body.simdOrientation = attitudeQuaternion(angles: angles, signs: signs)
    for (i, blade) in blades.enumerated() where spin {
      blade.eulerAngles.y = CGFloat(i) * 0.82 + 0.23 + (i % 2 == 0 ? phase : -phase)
    }
    SCNTransaction.commit()
    // SCNView observes scene mutations and schedules its own Metal pass.
    return true
  }

  // GPU readback only on explicit PNG export. Share the exact camera and scene.
  func snapshot() -> NSImage {
    SCNTransaction.flush()
    let renderer = SCNRenderer(device: view.device, options: nil)
    renderer.scene = scene
    renderer.pointOfView = camera
    return renderer.snapshot(atTime: 0, with: CGSize(width: 1080, height: 984),
                             antialiasingMode: .multisampling4X)
  }
}
