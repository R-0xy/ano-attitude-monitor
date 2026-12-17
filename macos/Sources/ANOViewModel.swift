import Foundation

struct Sample {
  let t: Double
  let data: [Double]
}
let names =
  [
    "Pitch", "Roll", "Yaw", "ACC X", "ACC Y", "ACC Z", "GYRO X", "GYRO Y", "GYRO Z", "MAG X",
    "MAG Y", "MAG Z",
  ] + (1...8).map { "CH\($0)" }

func niceScale(_ peak: Double) -> Double {
  guard peak.isFinite, peak > 0 else { return 1 }
  let unit = pow(10.0, floor(log10(peak)))
  return ([1.0, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10].first { $0 * unit >= peak } ?? 10) * unit
}

enum LogFilter: String, CaseIterable {
  case all = "全部帧"
  case attitude = "姿态与传感器 (AF/01/02)"
  case remote = "遥控与电机 (AE/03/05/06)"
  case user = "用户通道 (A1/F1)"
  case errors = "仅校验错误 (ERR)"
  func matches(_ packet: Packet) -> Bool {
    switch self {
    case .all: return true
    case .attitude: return [0xaf, 1, 2].contains(packet.code)
    case .remote: return [0xae, 3, 5, 6].contains(packet.code)
    case .user: return [0xa1, 0xf1].contains(packet.code)
    case .errors: return !packet.valid
    }
  }
}

struct LogEntry {
  let id: Int
  let t: Double
  let packet: Packet
  let summary: String
}

final class ANOViewModel {
  let serial = POSIXSerialPort()
  var config = SerialConfig()
  private var parser = ANOProtocol()
  var mode = ProtocolMode.initial { didSet { if mode != oldValue { restart() } } }
  var little = false, bigFloat = false, tolerate = false
  var demo = false, paused = false, auto = true
  var enabled = names.indices.map { $0 < 2 }
  var limit = 200, range = 90.0
  var received = 0, transmitted = 0, valid = 0, errors = 0
  private var times = [Double]()
  private(set) var logRevision = 0
  private(set) var rows = [LogEntry]()
  var samples = [Sample]()
  var raw = Data()
  var angle = Angles(), offset = Angles()
  var sensors = Array(repeating: 0, count: 9)
  var channels = Array(repeating: Double.nan, count: 8)
  var remote: [Int]?, motors: [Int]?, voltage: Double?
  var hasActiveMotors: Bool { motors?.contains { $0 > 0 } == true }
  var status: (altitudeCM: Int32, flyMode: UInt8, armed: UInt8)?
  var hasAF = false, hasSensors = false
  var path = "", note = ""
  var epoch = ProcessInfo.processInfo.systemUptime
  var now: Double { ProcessInfo.processInfo.systemUptime - epoch }
  var adjusted: Angles {
    Angles(
      pitch: angle.pitch - offset.pitch, roll: angle.roll - offset.roll, yaw: angle.yaw - offset.yaw
    )
  }
  var source: String {
    if demo { return "离线模拟" }
    if !serial.isOpen { return "未连接" }
    return path.hasPrefix("/dev/ttys") ? "PTY 回环" : "串口已打开"
  }

  func reset() {
    received = 0
    transmitted = 0
    valid = 0
    errors = 0
    times = []
    rows = []
    logRevision += 1
    raw = Data()
  }

  func restart() {
    reset()
    samples = []
    parser = ANOProtocol(mode: mode)
    paused = false
    angle = Angles()
    offset = Angles()
    hasAF = false
    hasSensors = false
    remote = nil
    motors = nil
    voltage = nil
    status = nil
    sensors = Array(repeating: 0, count: 9)
    channels = Array(repeating: .nan, count: 8)
    epoch = ProcessInfo.processInfo.systemUptime
    note = ""
  }

  // Use arrival times from the serial queue, including bursts during a busy UI frame.
  func frequency(at t: Double) -> Int {
    // Integrate the count in (u-1, u] over recent u, independently of render ticks.
    // Each arrival contributes the fraction of windows it belongs to. This avoids
    // sampling bias when USB batches coincide with timer callbacks.
    let span = min(1.0, max(0, t - 1))
    let cutoff = t - 1 + 1e-8
    if let first = times.first, first <= cutoff - span {
      times.removeFirst(times.firstIndex { $0 > cutoff - span } ?? times.count)
    }
    guard let last = times.last, t - last < 0.25, span > 1e-6 else {
      return times.count - (times.firstIndex { $0 > cutoff } ?? times.count)
    }
    var total = 0.0
    for arrival in times {
      let overlap = min(t, arrival + 1) - max(t - span, arrival)
      total += max(0, overlap)
    }
    return Int((total / span).rounded())
  }

  func simulate(at t: Double) {
    guard demo, !serial.isOpen else { return }
    ingest(Packet.demo(t, mode: mode, little: little, bigFloat: bigFloat), at: epoch + t)
  }

  func send(_ data: Data) throws {
    let n = try serial.write(data)
    transmitted += n
    note = "发送 \(n) B"
  }

  private func decode(_ p: Packet) -> String {
    switch p.code {
    case 0xaf, 1:
      guard let (a, w) = p.attitude(standard: mode == .rpy, little: little) else { return "" }
      hasAF = true
      angle = a
      if p.code == 0xaf {
        sensors = Array(w.prefix(9))
        hasSensors = true
      }
      status = p.status
      var text = String(format: "P %+.2f  R %+.2f  Y %+.2f", a.pitch, a.roll, a.yaw)
      if let status {
        text += "  ALT \(status.altitudeCM) cm  MODE \(status.flyMode)  ARM \(status.armed)"
      }
      return text
    case 2:
      sensors = p.signedWords()
      hasSensors = true
      return sensors.map(String.init).joined(separator: " ")
    case 0xa1, 0xf1:
      let values = p.channels(big: bigFloat)
      channels = values + Array(repeating: .nan, count: 8 - values.count)
      return values.map { String(format: "%.4g", $0) }.joined(separator: " ")
    default:
      let w = p.words(little: little)
      switch p.code {
      case 0xae:
        remote = Array(w.prefix(9))
        motors = Array(w[9...12])
        voltage = Double(w[13]) / 100
      case 3: remote = Array(w.prefix(9))
      case 5: voltage = Double(w[0]) / 100
      case 6: motors = w
      default: break
      }
      return w.map(String.init).joined(separator: " ")
    }
  }

  private func sample(at t: Double) {
    let attitude = hasAF ? angle.values : Array(repeating: Double.nan, count: 3)
    let imu = hasSensors ? sensors.map(Double.init) : Array(repeating: Double.nan, count: 9)
    samples.append(Sample(t: t, data: attitude + imu + channels))
    if samples.count > limit { samples.removeFirst(samples.count - limit) }
  }

  func ingest(_ bytes: Data, at timestamp: Double = ProcessInfo.processInfo.systemUptime) {
    guard timestamp >= epoch else { return }
    received += bytes.count
    raw.append(bytes)
    raw = raw.suffix(128)
    let t = timestamp - epoch
    // Coalesce simultaneous updates of different fields, preserving repeated frames.
    var changed = Set<UInt8>()
    for p in parser.feed(bytes) {
      if p.valid {
        valid += 1
        times.append(t)
      } else {
        errors += 1
      }
      var summary = "校验失败"
      if p.valid || tolerate {
        if !paused && (LogFilter.attitude.matches(p) || LogFilter.user.matches(p)) {
          if changed.contains(p.code) {
            sample(at: t)
            changed.removeAll()
          }
          changed.insert(p.code)
        }
        summary = decode(p)
      }
      logRevision += 1
      rows.append(LogEntry(id: logRevision, t: t, packet: p, summary: summary))
      if rows.count > 300 { rows.removeFirst() }
    }
    if !changed.isEmpty { sample(at: t) }
  }

  var csv: String {
    (["seconds," + names.joined(separator: ",")]
      + samples.map { sample in
        ([String(sample.t)] + sample.data.map { $0.isFinite ? String($0) : "" }).joined(
          separator: ",")
      }).joined(separator: "\n") + "\n"
  }
}
