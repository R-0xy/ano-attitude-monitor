import Foundation

@main struct Tests {
  static func main() throws {
    let paths = Set(["usbserial-1", "wchusbserial", "usbmodem", "SLAB_USBtoUART", "CH341",
                     "FTDI", "pl2303", "ttyUSB0", "serial-A", "CP2102"].map { "/dev/cu." + $0 })
    let flags = Dictionary(uniqueKeysWithValues: paths.map { ($0, false) })
    let mixed = paths.union(["/dev/cu.Bluetooth-Serial", "/dev/cu.debug-console", "/dev/cu.unknown"])
    let usb = SerialPortDiscovery.resolvedPorts(mixed, ioKitUSBFlags: flags)
    precondition(Set(usb.map(\.path)) == paths && usb.allSatisfy(\.isUSB))
    precondition(SerialPortDiscovery.resolvedPorts(["/dev/cu.unknown"],
      ioKitUSBFlags: ["/dev/cu.unknown": true]).count == 1)
    print("PASS DriverKit false flag fallback, USB names and system filtering",
          "USB:", SerialPortDiscovery.listPorts().count,
          "ST-Link without VCP:", SerialPortDiscovery.hasSTLinkWithoutVCP())
    let nose: SIMD3<Float> = [0, 0, -1]
    let q = attitudeQuaternion(angles: Angles(pitch: -30, yaw: 90))
    let dir = q.act(nose)
    precondition(abs(dir.x - sqrt(0.75)) < 1e-4 && abs(dir.y - 0.5) < 1e-4 && abs(dir.z) < 1e-4)
    let angles = Angles(pitch: -24.77, roll: 16.62)
    let tilted = attitudeQuaternion(angles: angles)
    precondition(tilted.act(nose).y > 0 && tilted.act([1, 0, 0]).y < 0)
    precondition(abs(tilted.act(nose).x) < 1e-4)
    let flipped = attitudeQuaternion(angles: angles, signs: [-1, -1, 1])
    precondition(flipped.act(nose).y < 0 && flipped.act([1, 0, 0]).y > 0)
    precondition([29, 38, 0, 0.029, 1200].map(niceScale) == [30, 40, 1, 0.03, 1500])
    print("PASS quaternion nose, bank, sign inversion, niceScale")

    func frame(_ code: UInt8, _ payload: [UInt8]) -> Data {
      let header: [UInt8] = (code < 10 || code == 0xf1) ? [0xaa, 0xaa] : [0x88]
      let b = header + [code, UInt8(payload.count)] + payload
      return Data(b + [b.reduce(0, &+)])
    }
    precondition(ProtocolMode.initial == .rpy)
    for mode in ProtocolMode.allCases {
      let reference = ANOViewModel()
      reference.mode = mode
      var bytes = [UInt8](repeating: 0, count: 128)
      let v4: Int32 = mode == .v4 ? 1 : 0
      let pry: Int32 = mode == .pry ? 1 : 0
      precondition(reference_batch(&bytes, 1, v4, pry, 1, 0) == 0)
      for powered: Int32 in [0, 1] {
        let n = reference_batch(&bytes, 128, v4, pry, powered, 7.5)
        let count = mode == .v4 ? 6 : 3
        reference.restart()
        for byte in bytes.prefix(n) { reference.ingest(Data([byte])) }
        precondition(reference.errors == 0 && reference.valid == (powered == 0 ? 1 : count))
        precondition(reference.angle == Angles(pitch: -24.77, roll: 16.62, yaw: powered == 0 ? 0 : 32))
        precondition(reference.hasActiveMotors == (powered != 0))
        if powered != 0 {
          precondition(reference.voltage == 11.78 && reference.remote?.first == 1420)
          precondition(reference.sensors[2] > 3000 && reference.channels.allSatisfy(\.isFinite))
          if mode == .v4 { precondition(reference.status?.altitudeCM == 185) }
        }
      }
    }
    print("PASS independent C vectors, all modes, byte splits, bare and powered")
    let model = ANOViewModel()
    for mode in ProtocolMode.allCases {
      model.mode = mode
      for le in [false, true] {
        for big in [false, true] {
          model.little = le
          model.bigFloat = big
          model.restart()
          let stream = Packet.demo(0, mode: mode, little: le, bigFloat: big)
          model.ingest(stream)
          precondition(model.angle == Angles(roll: 32))
          precondition(model.valid == (mode == .v4 ? 6 : 3) && model.errors == 0)
          precondition(model.channels[3] == 32 && model.voltage == 11.72)
          precondition(model.remote?.first == 1400 && model.motors == [1480, 1320, 1320, 1480])
          precondition(model.sensors[2] > 3400 && model.sensors[2] < 3500)
          precondition(model.samples.count == 1 && model.samples[0].data.allSatisfy(\.isFinite))
          if mode != .v4 {
            var words = [-2] + Array(repeating: 0, count: 8) + [125, -275, 355, 0, 7]
            if mode == .rpy { words.swapAt(9, 10) }
            let b = words.flatMap { v -> [UInt8] in
              let word = Int16(v)
              return withUnsafeBytes(of: le ? word.littleEndian : word.bigEndian, Array.init)
            }
            model.ingest(frame(0xaf, b))
            precondition(
              model.sensors[0] == -2 && model.angle == Angles(pitch: 1.25, roll: -2.75, yaw: 35.5))
          }
          for n in (1...8).reversed() {
            let payload = (1...n).flatMap { i in
              let bits = Float(-i).bitPattern
              return withUnsafeBytes(of: big ? bits.bigEndian : bits.littleEndian, Array.init)
            }
            model.ingest(frame(mode == .v4 ? 0xf1 : 0xa1, payload))
            precondition(Array(model.channels.prefix(n)) == (1...n).map { -Double($0) })
            precondition(model.channels.dropFirst(n).allSatisfy(\.isNaN))
          }
        }
      }
      let good = Packet.demo(1, mode: mode)
      var parser = ANOProtocol(mode: mode)
      let codes: [UInt8] = mode == .v4 ? [1, 2, 3, 5, 6, 0xf1] : [0xaf, 0xae, 0xa1]
      let first = Data(parser.feed(good)[0].raw)
      var bad = first
      bad[bad.count - 1] ^= 1
      let noise: [UInt8] = [0x88, 0x88, 0xaf, 27, 0xaa, 0xaa, 1, 0, 0xaa]
      let stream = Data("UART\r\n".utf8) + noise + bad + good + good
      for i in 0...stream.count {
        var decoder = ANOProtocol(mode: mode)
        let result = decoder.feed(stream.prefix(i)) + decoder.feed(stream.suffix(from: i))
        precondition(result.map(\.code) == [codes[0]] + codes + codes)
        precondition(!result[0].valid && result.dropFirst().allSatisfy(\.valid))
      }
      let overlap = Data(first.prefix(5)) + first
      precondition(overlap.flatMap { parser.feed(Data([$0])) }.map(\.valid) == [false, true])
      model.restart()
      model.tolerate = false
      model.ingest(bad)
      precondition(!model.hasAF && model.errors == 1)
      model.tolerate = true
      model.ingest(bad)
      precondition(model.hasAF && model.errors == 2 && model.valid == 0)
      model.ingest(good)
      let counts = LogFilter.allCases.map { f in model.rows.filter { f.matches($0.packet) }.count }
      precondition(counts == (mode == .v4 ? [8, 4, 3, 1, 2] : [5, 3, 1, 1, 2]))
      print(
        "PASS \(mode.rawValue) endian, demo, \(stream.count+1) splits, noise, overlap, checksum modes, log filters"
      )
    }
    model.restart()
    model.ingest(frame(1, [0, 100, 255, 156, 0, 125, 255, 255, 255, 156, 7, 1]))
    precondition(model.angle == Angles(pitch: -1, roll: 1, yaw: 1.25))
    precondition(
      model.status?.altitudeCM == -100 && model.status?.flyMode == 7 && model.status?.armed == 1)
    model.ingest(frame(2, [128, 0] + Array(repeating: 0, count: 16)))
    precondition(model.sensors[0] == -32768)
    model.ingest(frame(3, Array(0...19)))
    precondition(model.remote?.count == 9 && model.remote?.last == 0x1011 && model.motors == nil)
    model.ingest(frame(5, [4, 176, 0, 0, 0, 0]))
    precondition(model.voltage == 12)
    model.ingest(frame(5, [4, 126, 0, 0]))
    precondition(model.voltage == 11.5)
    model.ingest(frame(6, [0, 1, 0, 2, 0, 3, 255, 255]))
    precondition(model.motors == [1, 2, 3, 65535])
    for code: UInt8 in [1, 2, 3, 5, 6, 0xf1, 0xa1, 0xaf, 0xae] {
      for n in 0...255 {
        let data = Array(frame(code, Array(repeating: 0, count: n)))
        if let p = Packet(data) {
          _ = p.words()
          _ = p.attitude()
          _ = p.status
          _ = p.channels()
          for i in 0..<data.count { precondition(Packet(Array(data.prefix(i))) == nil) }
        } else {
          var decoder = ANOProtocol(mode: code < 10 || code == 0xf1 ? .v4 : .pry)
          precondition(decoder.feed(Data(data)).isEmpty)
        }
      }
    }
    print("PASS V4 field fixtures, 2304 length cases, truncated packets")
    model.mode = .pry
    model.limit = 100
    model.demo = true
    for i in 0..<120 {
      let t = Double(i) / 20
      model.simulate(at: t)
      let rate = model.frequency(at: t)
      if i >= 20 { precondition(rate == 60) }
    }
    // Delay one tick and then stop completely.
    precondition(model.frequency(at: 6) == 60 && model.frequency(at: 8) == 0)
    model.paused = true
    let csv = model.csv
    model.simulate(at: 9)
    precondition(model.samples.count == 100 && csv == model.csv && model.valid == 363)
    let lines = csv.split(separator: "\n")
    precondition(lines.count == 101 && lines.allSatisfy { $0.split(separator: ",").count == 21 })
    precondition(
      lines[0]
        == "seconds,Pitch,Roll,Yaw,ACC X,ACC Y,ACC Z,GYRO X,GYRO Y,GYRO Z,MAG X,MAG Y,MAG Z,CH1,CH2,CH3,CH4,CH5,CH6,CH7,CH8"
    )
    let revision = model.logRevision
    model.restart()
    precondition(!model.hasAF && model.remote == nil && model.samples.isEmpty && model.valid == 0)
    precondition(model.rows.isEmpty && model.logRevision > revision)
    let burst = ANOViewModel()
    burst.mode = .pry
    let af = Data(Packet.demo(0, mode: .pry).prefix(32))
    for batch in 0...20 {
      let arrival = Double(batch) / 5
      for _ in 0..<4 { burst.ingest(af, at: burst.epoch + arrival) }
      if batch >= 10 {
        for offset in [0.0, 0.011, 0.067, 0.19] {
          precondition(burst.frequency(at: arrival + offset) == 20)
        }
      }
    }
    precondition(burst.frequency(at: 5.01) == 0)
    print("PASS 20-channel CSV, window, Hz including 4-frame bursts, pause, reset")
    var decoder = ANOProtocol(mode: .pry)
    model.demo = false
    let serial = model.serial
    let ready = DispatchSemaphore(value: 0)
    var frames = [Packet]()
    serial.onReceive = { data in
      frames += decoder.feed(data)
      if frames.count >= 3 { ready.signal() }
    }
    let disconnected = DispatchSemaphore(value: 0)
    serial.onDisconnect = { reason in
      precondition(!reason.isEmpty)
      disconnected.signal()
    }
    try serial.open(path: String(cString: start_pty()), config: SerialConfig())
    send_tests()
    precondition(ready.wait(timeout: .now() + 3) == .success)
    try model.send(Data([0x45, 0x46]))
    precondition(model.transmitted == 2 && check_tx() == 1)
    hangup_pty()
    precondition(disconnected.wait(timeout: .now() + 3) == .success && !serial.isOpen)
    serial.close()
    precondition(frames.count == 3 && frames.allSatisfy(\.valid))
    precondition(frames[0].attitude()?.0 == Angles(pitch: -327.68, roll: 327.67, yaw: -3276.8))
    precondition(frames[1].attitude()?.0 == Angles(pitch: -24.77, roll: 16.62))
    precondition(frames[1].attitude(standard: true)?.0 == Angles(pitch: 16.62, roll: -24.77))
    precondition(frames[2].channels() == [-1, 2, 0.5, -4, 5, 6, 7, 8.25])
    print(
      "PASS reference_encoder.c → openpty → SerialEngine → ANOProtocol: NaN, clamp, AF × 2, P-R-Y/R-P-Y, A1 × 8, TX × 2, disconnect"
    )
  }
}
