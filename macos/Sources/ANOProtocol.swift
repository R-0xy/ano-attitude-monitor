import Foundation
import simd

enum ProtocolMode: String, CaseIterable {
  case pry, rpy, v4
  #if ANO_DEFAULT_PRY
    static let initial = ProtocolMode.pry
  #else
    static let initial = ProtocolMode.rpy
  #endif
  var title: String {
    switch self {
    case .pry: return "V2.6 兼容 (P-R-Y)"
    case .rpy: return "V2.6 标准 (R-P-Y)"
    case .v4: return "ANO V4 (0xAA 0xAA)"
    }
  }
}

struct Angles: Equatable {
  var pitch = 0.0, roll = 0.0, yaw = 0.0
  var values: [Double] { [pitch, roll, yaw] }
}

// World Y is up. A level aircraft looks along -Z. Apply intrinsic rotations.
func attitudeQuaternion(angles a: Angles, signs: [Double] = [1, 1, 1]) -> simd_quatf {
  let r = Double.pi / 180
  let s = signs.count == 3 ? signs : [1, 1, 1]
  let yaw = simd_quatf(angle: Float(-a.yaw * r * s[2]), axis: [0, 1, 0])
  let pitch = simd_quatf(angle: Float(-a.pitch * r * s[0]), axis: [1, 0, 0])
  let roll = simd_quatf(angle: Float(-a.roll * r * s[1]), axis: [0, 0, 1])
  return yaw * pitch * roll
}

struct Packet {
  let raw: [UInt8]
  let valid: Bool
  let code: UInt8
  let size: Int
  private let start: Int

  // Establish structural invariants even for checksum errors shown in tolerant mode.
  static func accepts(_ code: UInt8, length: Int, v4: Bool) -> Bool {
    switch (v4, code) {
    case (false, 0xaf), (false, 0xae): return length == 28
    case (false, 0xa1), (true, 0xf1): return (4...32).contains(length) && length % 4 == 0
    case (true, 1): return length == 12
    case (true, 2): return length == 18
    case (true, 3): return length == 20
    case (true, 5): return length == 4 || length == 6
    case (true, 6): return length == 8
    default: return false
    }
  }

  init?(_ bytes: [UInt8]) {
    let v4 = bytes.starts(with: [0xaa, 0xaa])
    start = v4 ? 4 : 3
    guard v4 || bytes.first == 0x88, bytes.count > start else { return nil }
    size = Int(bytes[start - 1])
    code = bytes[start - 2]
    guard bytes.count == size + start + 1, Self.accepts(code, length: size, v4: v4) else {
      return nil
    }
    raw = bytes
    valid = bytes.dropLast().reduce(0, &+) == bytes.last
  }

  func words(little: Bool = false) -> [Int] {
    let le = little && start == 3  // V4 integer fields are always big-endian.
    return stride(from: start, to: start + size, by: 2).map { i in
      Int(raw[le ? i + 1 : i]) * 256 + Int(raw[le ? i : i + 1])
    }
  }

  func signedWords(little: Bool = false) -> [Int] {
    words(little: little).map { Int(Int16(truncatingIfNeeded: $0)) }
  }

  func attitude(standard: Bool = false, little: Bool = false) -> (Angles, [Int])? {
    guard code == 0xaf || code == 1 else { return nil }
    let w = signedWords(little: little)
    let base = code == 1 ? 0 : 9
    let rollFirst = code == 1 || standard
    return (
      Angles(
        pitch: Double(w[base + (rollFirst ? 1 : 0)]) / 100,
        roll: Double(w[base + (rollFirst ? 0 : 1)]) / 100,
        yaw: Double(w[base + 2]) / (code == 1 ? 100 : 10)), w
    )
  }

  var status: (altitudeCM: Int32, flyMode: UInt8, armed: UInt8)? {
    guard code == 1 else { return nil }
    let altitude = raw[(start + 6)..<(start + 10)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    return (Int32(bitPattern: altitude), raw[start + 10], raw[start + 11])
  }

  func channels(big: Bool = false) -> [Double] {
    guard code == 0xa1 || code == 0xf1 else { return [] }
    return stride(from: start, to: start + size, by: 4).map { i in
      let bytes = raw[i..<(i + 4)]
      let bits = bytes.enumerated().reduce(UInt32(0)) { result, pair in
        result | (UInt32(pair.element) << ((big ? 3 - pair.offset : pair.offset) * 8))
      }
      return Double(Float(bitPattern: bits))
    }
  }
}

struct ANOProtocol {
  private var pending = [UInt8]()
  let v4: Bool
  init(mode: ProtocolMode = .initial) { v4 = mode == .v4 }

  mutating func feed(_ chunk: Data) -> [Packet] {
    pending.append(contentsOf: chunk)
    var frames = [Packet]()
    let header = v4 ? 4 : 3
    var i = 0
    while i < pending.count {
      guard pending[i] == (v4 ? 0xaa : 0x88) else {
        i += 1
        continue
      }
      guard i + header <= pending.count else { break }
      let size = Int(pending[i + header - 1])
      guard !v4 || pending[i + 1] == 0xaa,
        Packet.accepts(pending[i + header - 2], length: size, v4: v4)
      else {
        i += 1
        continue
      }
      let end = i + size + header + 1
      guard end <= pending.count else { break }
      guard let frame = Packet(Array(pending[i..<end])) else {
        i += 1
        continue
      }
      frames.append(frame)
      // A checksum failure may hide a valid header inside the candidate.
      i = frame.valid ? end : i + 1
    }
    pending.removeFirst(i)
    return frames
  }
}

extension Packet {
  // Send only wire bytes. Even the offline source must go through the streaming decoder.
  static func demo(
    _ t: Double, mode: ProtocolMode = .initial, little: Bool = false, bigFloat: Bool = false
  ) -> Data {
    let v4 = mode == .v4
    var stream = Data()
    func frame(_ code: UInt8, _ payload: [UInt8]) {
      let prefix: [UInt8] = v4 ? [0xaa, 0xaa] : [0x88]
      let bytes = prefix + [code, UInt8(payload.count)] + payload
      stream.append(contentsOf: bytes)
      stream.append(bytes.reduce(0, &+))
    }
    func pack(_ values: [Int]) -> [UInt8] {
      values.flatMap { value -> [UInt8] in
        let u = UInt16(truncatingIfNeeded: value)
        let hi = UInt8(u >> 8)
        let lo = UInt8(truncatingIfNeeded: u)
        return little && !v4 ? [lo, hi] : [hi, lo]
      }
    }
    func pose(_ time: Double) -> Angles {
      Angles(pitch: 24 * sin(1.7 * time), roll: 32 * cos(time), yaw: 72 * sin(0.5 * time))
    }
    let a = pose(t)
    let inverse = attitudeQuaternion(angles: a).inverse
    // Project world vectors into the sensor basis (right, forward, up).
    // The small relative rotation over 1 ms gives body angular velocity.
    let acc = inverse.act([0, 4096, 0])
    let mag = inverse.act([35, -235, -405])
    let gyro =
      (inverse * attitudeQuaternion(angles: pose(t + 0.001))).imag * (2000 * 180 / Float.pi * 16.4)
    let imu = [acc, gyro, mag].flatMap { v in [v.x, -v.z, v.y].map { Int($0.rounded()) } }
    let p = Int((a.pitch * 100).rounded())
    let r = Int((a.roll * 100).rounded())
    let throttle = 1400 + Int(78 * sin(0.85 * t))
    let dx = r / 40
    let dy = p / 32
    let rc =
      [throttle, 1500 + Int(a.yaw * 3), 1500 + r / 10, 1500 + p / 10]
      + (1...5).map { 1500 + Int(190 * sin(t * 0.6 + Double($0))) }
    let motors = [throttle + dx + dy, throttle - dx + dy, throttle - dx - dy, throttle + dx - dy]
    let voltage = 1180 - (throttle - 1320) / 10
    if v4 {
      frame(1, pack([r, p, Int((a.yaw * 100).rounded()), 0, 120 + Int(35 * sin(t))]) + [2, 1])
      frame(2, pack(imu))
      frame(3, pack(rc + [0]))
      frame(5, pack([voltage, 0]))
      frame(6, pack(motors))
    } else {
      let pair = mode == .pry ? [p, r] : [r, p]
      frame(0xaf, pack(imu + pair + [Int((a.yaw * 10).rounded()), 0, 0]))
      frame(0xae, pack(rc + motors + [voltage]))
    }
    // Steady-state first-order low-pass response to each sinusoidal setpoint.
    func filtered(_ omega: Double, _ tau: Double, _ input: (Double) -> Double) -> Double {
      let ratio = omega * tau
      return input(t - atan(ratio) / omega) / sqrt(1 + ratio * ratio)
    }
    let values = [
      filtered(1.7, 0.16) { pose($0).pitch }, a.pitch,
      filtered(1, 0.23) { pose($0).roll }, a.roll,
      12 * sin(3 * t), 9 * cos(2 * t), Double(dx), Double(dy),
    ]
    let floats = values.flatMap { value -> [UInt8] in
      let bits = Float(value).bitPattern
      return (0..<4).map { UInt8(truncatingIfNeeded: bits >> ((bigFloat ? 3 - $0 : $0) * 8)) }
    }
    frame(v4 ? 0xf1 : 0xa1, floats)
    return stream
  }
}
