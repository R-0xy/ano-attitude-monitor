// Adapted from XCOM-Mac (MIT). See LICENSE.
import Foundation
import IOKit
import IOKit.serial

// MARK: - 串口参数定义

enum SerialParity: String, CaseIterable, Identifiable {
  case none = "None"
  case odd = "Odd"
  case even = "Even"

  var id: String { rawValue }
  var shortCode: String {
    switch self {
    case .none: return "N"
    case .odd: return "O"
    case .even: return "E"
    }
  }
}

enum SerialStopBits: Int, CaseIterable, Identifiable {
  case one = 1
  case two = 2

  var id: Int { rawValue }
  var displayName: String { "\(rawValue)" }
}

enum SerialDataBits: Int, CaseIterable, Identifiable {
  case eight = 8
  case seven = 7
  case six = 6
  case five = 5

  var id: Int { rawValue }
  var displayName: String { "\(rawValue)" }
}

struct SerialConfig: Equatable {
  var baudRate: Int = 115200
  var dataBits: SerialDataBits = .eight
  var stopBits: SerialStopBits = .one
  var parity: SerialParity = .none
  var rtsCtsFlowControl: Bool = false
  var dtr: Bool = false
  var rts: Bool = false

  var summary: String {
    "\(baudRate) \(dataBits.rawValue)\(parity.shortCode)\(stopBits.rawValue)"
  }
}

// MARK: - 串口设备信息

struct SerialPortInfo: Identifiable, Hashable {
  let path: String
  let name: String
  let descriptionText: String
  let isUSB: Bool

  var id: String { path }

  var displayLabel: String {
    if descriptionText.isEmpty {
      return name
    }
    return "\(name) (\(descriptionText))"
  }
}

enum SerialPortDiscovery {
  /// 通过 IOKit 枚举所有串口，并补充 USB 产品名信息，USB 串口排在最前
  static func listPorts(includeSystemPorts: Bool = false) -> [SerialPortInfo] {
    var ioKitDescriptions: [String: String] = [:]
    var ioKitUSBFlags: [String: Bool] = [:]

    if let matching = IOServiceMatching(kIOSerialBSDServiceValue) as NSMutableDictionary? {
      matching[kIOSerialBSDTypeKey] = kIOSerialBSDAllTypes
      var iterator: io_iterator_t = 0
      if IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS {
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
          defer { IOObjectRelease(service) }
          if let calloutRef = IORegistryEntryCreateCFProperty(
            service,
            kIOCalloutDeviceKey as CFString,
            kCFAllocatorDefault,
            0
          )?.takeRetainedValue() as? String {
            let (desc, isUSB) = inspectParentUSBInfo(for: service)
            ioKitDescriptions[calloutRef] = desc
            ioKitUSBFlags[calloutRef] = isUSB
          }
        }
      }
    }

    // 同时扫描 /dev/cu.* 以兼容所有驱动
    let fm = FileManager.default
    let devItems = (try? fm.contentsOfDirectory(atPath: "/dev")) ?? []
    var allPaths = Set<String>(ioKitDescriptions.keys)
    for item in devItems where item.hasPrefix("cu.") {
      allPaths.insert("/dev/\(item)")
    }

    return resolvedPorts(allPaths, descriptions: ioKitDescriptions, ioKitUSBFlags: ioKitUSBFlags,
                         includeSystemPorts: includeSystemPorts)
  }

  static func resolvedPorts(
    _ allPaths: Set<String>, descriptions: [String: String] = [:],
    ioKitUSBFlags: [String: Bool], includeSystemPorts: Bool = false
  ) -> [SerialPortInfo] {
    var ports: [SerialPortInfo] = []
    for path in allPaths {
      let shortName = (path as NSString).lastPathComponent
      let lower = shortName.lowercased()
      let system = classifySystemPort(shortName)
      let guessedUSB = system.isEmpty && [
        "usbserial", "wchusbserial", "usbmodem", "slab_usbtouart", "ch34", "ftdi",
        "cp210", "pl2303", "ttyusb", "serial",
      ].contains(where: lower.contains)
      // DriverKit can publish the callout before its USB ancestry is visible.
      let isUSB = (ioKitUSBFlags[path] == true) || guessedUSB
      if !includeSystemPorts && (!isUSB || !system.isEmpty) { continue }
      let label = descriptions[path] ?? ""
      let desc = label.isEmpty ? (isUSB ? "USB 串口" : system) : label

      ports.append(
        SerialPortInfo(
          path: path,
          name: shortName,
          descriptionText: desc,
          isUSB: isUSB
        ))
    }

    ports.sort { a, b in
      func rank(_ item: SerialPortInfo) -> Int {
        let text = item.displayLabel.lowercased()
        return ["ch34", "wch", "cp210", "slab", "ftdi", "usbserial"].firstIndex(
          where: text.contains) ?? 6
      }
      if rank(a) != rank(b) { return rank(a) < rank(b) }
      if a.isUSB != b.isUSB {
        return a.isUSB && !b.isUSB
      }
      return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
    return ports
  }

  private static func classifySystemPort(_ name: String) -> String {
    let lower = name.lowercased()
    if lower.contains("bluetooth") { return "蓝牙" }
    if lower.contains("debug-console") { return "系统调试" }
    return ""
  }

  private static func property(_ node: io_object_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(node, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
  }

  private static func usbProduct(_ node: io_object_t) -> String? {
    for name in ["USB Product Name", "kUSBProductString", "USBProductString"] {
      if let value = (property(node, name) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
        !value.isEmpty { return value }
    }
    return nil
  }

  static func hasSTLinkWithoutVCP() -> Bool {
    var devices: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"),
                                       &devices) == KERN_SUCCESS else { return false }
    defer { IOObjectRelease(devices) }
    while case let device = IOIteratorNext(devices), device != 0 {
      defer { IOObjectRelease(device) }
      guard property(device, "idVendor") as? Int == 0x0483 else { continue }
      let product = usbProduct(device)?.lowercased().filter { $0.isLetter || $0.isNumber } ?? ""
      let pid = property(device, "idProduct") as? Int ?? 0
      guard product.contains("stlink") || [0x3744, 0x3748, 0x374b, 0x374d, 0x374e, 0x374f]
        .contains(pid) else { continue }
      // Match the debugger's own descendants, even with other USB UARTs attached.
      var children: io_iterator_t = 0
      guard IORegistryEntryCreateIterator(device, kIOServicePlane,
        IOOptionBits(kIORegistryIterateRecursively), &children) == KERN_SUCCESS else { continue }
      defer { IOObjectRelease(children) }
      var hasVCP = false
      while case let child = IOIteratorNext(children), child != 0 {
        defer { IOObjectRelease(child) }
        if property(child, kIOCalloutDeviceKey) is String {
          hasVCP = true
          break
        }
      }
      if !hasVCP { return true }
    }
    return false
  }

  private static func inspectParentUSBInfo(for service: io_object_t) -> (String, Bool) {
    var current = service
    IOObjectRetain(current)
    defer { IOObjectRelease(current) }
    var product: String?, vendor: String?, generic: String?
    var foundUSB = false
    for depth in 0..<24 {
      product = product ?? usbProduct(current)
      generic = generic ?? property(current, "Product Name") as? String
      vendor = vendor ?? property(current, "USB Vendor Name") as? String
      let driver = (property(current, "IOClass") as? String ?? "").lowercased()
      if product != nil || vendor != nil ||
        ["appleusbchcom", "ch34", "ftdi", "cp210", "cdc", "pl2303"].contains(where: driver.contains)
      { foundUSB = true }
      if let vid = property(current, "idVendor") as? Int {
        let chips = [0x1A86: "CH340/WCH", 0x10C4: "CP210x", 0x0403: "FTDI",
                     0x067B: "PL2303", 0x0483: "STMicroelectronics"]
        return (chips[vid] ?? product ?? generic ?? vendor ?? "USB 串口", true)
      }
      var parent: io_object_t = 0
      guard depth < 23, IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
        == KERN_SUCCESS, parent != 0 else { break }
      IOObjectRelease(current)
      current = parent
    }
    return (foundUSB ? product ?? generic ?? vendor ?? "USB 串口" : "", foundUSB)
  }
}

// MARK: - 十六进制与文本编解码工具

enum SerialCodecError: LocalizedError {
  case invalidHexString(String)
  case emptyHexString
  var errorDescription: String? {
    switch self {
    case .invalidHexString(let token):
      return "无效的 16 进制内容：\"\(token)\"（请输入 0-9 / A-F，如 AA 55 0D 0A）"
    case .emptyHexString:
      return "发送区为空或不包含有效的 16 进制字节"

    }
  }
}

enum SerialCodec {
  /// 解析 16 进制字符串（支持空格/逗号/换行分隔、0x 前缀、连续偶数位如 AA55）
  static func parseHex(_ input: String) throws -> Data {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw SerialCodecError.emptyHexString
    }

    let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;"))
    let rawTokens = trimmed.components(separatedBy: separators).filter { !$0.isEmpty }
    var bytes: [UInt8] = []

    for raw in rawTokens {
      var token = raw
      if token.hasPrefix("0x") || token.hasPrefix("0X") {
        token = String(token.dropFirst(2))
      }
      guard !token.isEmpty else {
        throw SerialCodecError.invalidHexString(raw)
      }
      if token.count <= 2 {
        guard let val = UInt8(token, radix: 16) else {
          throw SerialCodecError.invalidHexString(raw)
        }
        bytes.append(val)
      } else {
        // 连续十六进制字符串，如 AA550D0A
        guard token.count % 2 == 0 else {
          throw SerialCodecError.invalidHexString(raw)
        }
        var idx = token.startIndex
        while idx < token.endIndex {
          let next = token.index(idx, offsetBy: 2)
          let pair = String(token[idx..<next])
          guard let val = UInt8(pair, radix: 16) else {
            throw SerialCodecError.invalidHexString(raw)
          }
          bytes.append(val)
          idx = next
        }
      }
    }

    guard !bytes.isEmpty else {
      throw SerialCodecError.emptyHexString
    }
    return Data(bytes)
  }

  /// 格式化字节流为大写十六进制，如 "48 65 6C 6C 6F "
  static func formatHex(_ data: Data) -> String {
    guard !data.isEmpty else { return "" }
    let hexChars: [UInt8] = Array("0123456789ABCDEF".utf8)
    var out: [UInt8] = []
    out.reserveCapacity(data.count * 3)
    for byte in data {
      out.append(hexChars[Int(byte >> 4)])
      out.append(hexChars[Int(byte & 0x0F)])
      out.append(0x20)  // ' '
    }
    return String(decoding: out, as: UTF8.self)
  }

}

// MARK: - POSIX 串口通信引擎

enum SerialPortError: LocalizedError {
  case openFailed(path: String, code: Int32)
  case configFailed(step: String, code: Int32)
  case notOpen
  case writeFailed(code: Int32)

  var errorDescription: String? {
    switch self {
    case .openFailed(let path, let code):
      let msg = String(cString: strerror(code))
      if code == EBUSY {
        return "串口 \(path) 正被其他程序占用（请先关闭占用它的终端或串口工具）"
      }
      if code == ENOENT {
        return "找不到串口 \(path)（请检查 USB-UART 数据线并刷新）"
      }
      return "打开串口失败（\(msg)），请检查设备权限或重新插拔 USB-UART"
    case .configFailed(let step, let code):
      return "配置失败 [\(step)]（\(String(cString: strerror(code)))），请检查波特率和驱动"
    case .notOpen:
      return "串口尚未打开"
    case .writeFailed(let code):
      return "发送失败：\(String(cString: strerror(code)))"
    }
  }
}

final class POSIXSerialPort {
  private let lock = NSLock()
  private var fd: Int32 = -1
  private var wakeReadFD: Int32 = -1
  private var wakeWriteFD: Int32 = -1
  private var readThread: Thread?
  private var stopRequested = false

  var onReceive: ((Data) -> Void)?
  var onDisconnect: ((String) -> Void)?

  var isOpen: Bool {
    lock.lock()
    defer { lock.unlock() }
    return fd >= 0
  }

  deinit {
    close()
  }

  func open(path: String, config: SerialConfig) throws {
    close()

    let openedFD = xcom_open_serial(path)
    guard openedFD >= 0 else {
      throw SerialPortError.openFailed(path: path, code: errno)
    }

    // 独占打开（忽略虚拟终端 PTY 不支持 TIOCEXCL 的情况）
    _ = xcom_ioctl_set_exclusive(openedFD)

    var options = termios()
    if tcgetattr(openedFD, &options) != 0 {
      let err = errno
      Darwin.close(openedFD)
      throw SerialPortError.configFailed(step: "tcgetattr", code: err)
    }

    cfmakeraw(&options)
    options.c_cflag |= tcflag_t(CLOCAL | CREAD)

    // 数据位
    options.c_cflag &= ~tcflag_t(CSIZE)
    switch config.dataBits {
    case .five: options.c_cflag |= tcflag_t(CS5)
    case .six: options.c_cflag |= tcflag_t(CS6)
    case .seven: options.c_cflag |= tcflag_t(CS7)
    case .eight: options.c_cflag |= tcflag_t(CS8)
    }

    // 停止位
    switch config.stopBits {
    case .one:
      options.c_cflag &= ~tcflag_t(CSTOPB)
    case .two:
      options.c_cflag |= tcflag_t(CSTOPB)
    }

    // 校验位
    switch config.parity {
    case .none:
      options.c_cflag &= ~tcflag_t(PARENB | PARODD)
    case .even:
      options.c_cflag |= tcflag_t(PARENB)
      options.c_cflag &= ~tcflag_t(PARODD)
    case .odd:
      options.c_cflag |= tcflag_t(PARENB | PARODD)
    }

    // 硬件流控
    if config.rtsCtsFlowControl {
      options.c_cflag |= tcflag_t(CRTSCTS)
    } else {
      options.c_cflag &= ~tcflag_t(CRTSCTS)
    }

    // 禁用软件流控；配合 O_NONBLOCK 与 poll()，设 VMIN=1 确保空缓冲返回 EAGAIN 而非 0
    options.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
    xcom_termios_set_vmin_vtime(&options, 1, 0)

    // 先尝试标准波特率，随后再通过 IOSSIOSPEED 设置任意精确波特率
    if let stdSpeed = standardSpeed(config.baudRate) {
      cfsetspeed(&options, stdSpeed)
    }

    if tcsetattr(openedFD, TCSANOW, &options) != 0 {
      let err = errno
      Darwin.close(openedFD)
      throw SerialPortError.configFailed(step: "tcsetattr", code: err)
    }

    // macOS IOSSIOSPEED 支持 115200 / 460800 / 921600 及任意自定义波特率
    // （虚拟 PTY 设备可能返回 ENOTTY，若已设置标准波特率则允许跳过）
    if xcom_ioctl_set_baud(openedFD, UInt(config.baudRate)) != 0 {
      let err = errno
      if standardSpeed(config.baudRate) == nil || (err != ENOTTY && err != EINVAL && err != ENOTSUP)
      {
        Darwin.close(openedFD)
        throw SerialPortError.configFailed(step: "IOSSIOSPEED", code: err)
      }
    }

    // 立即同步 DTR / RTS 状态（默认取消断言，避免带 CH340 一键下载电路的开发板停留在复位态）
    if !path.hasPrefix("/dev/ttys") {
      _ = xcom_ioctl_set_modem_lines(openedFD, config.dtr ? 1 : 0, config.rts ? 1 : 0)
    }

    usleep(5000)  // Let DriverKit settle after the control-line change.
    tcflush(openedFD, TCIOFLUSH)

    // 创建唤醒管道，确保 close() 可以零延迟退出读线程
    var pipes: [Int32] = [-1, -1]
    if pipe(&pipes) == 0 {
      _ = fcntl(pipes[0], F_SETFL, O_NONBLOCK)
      _ = fcntl(pipes[1], F_SETFL, O_NONBLOCK)
    }

    lock.lock()
    self.fd = openedFD
    self.wakeReadFD = pipes[0]
    self.wakeWriteFD = pipes[1]
    self.stopRequested = false
    lock.unlock()

    let thread = Thread { [weak self] in
      self?.readLoop(serialFD: openedFD, wakeFD: pipes[0])
    }
    thread.name = "ANO.SerialReadThread"
    thread.qualityOfService = .userInteractive
    lock.lock()
    self.readThread = thread
    lock.unlock()
    thread.start()
  }

  func setModemLines(dtr: Bool, rts: Bool) {
    lock.lock()
    let currentFD = fd
    lock.unlock()
    guard currentFD >= 0 else { return }
    _ = xcom_ioctl_set_modem_lines(currentFD, dtr ? 1 : 0, rts ? 1 : 0)
  }

  @discardableResult
  func write(_ data: Data) throws -> Int {
    lock.lock()
    let currentFD = fd
    lock.unlock()
    guard currentFD >= 0 else {
      throw SerialPortError.notOpen
    }
    guard !data.isEmpty else { return 0 }

    var totalWritten = 0
    try data.withUnsafeBytes { rawBuf in
      guard let base = rawBuf.baseAddress else { return }
      while totalWritten < data.count {
        let ptr = base.advanced(by: totalWritten)
        let remaining = data.count - totalWritten
        let n = Darwin.write(currentFD, ptr, remaining)
        if n > 0 {
          totalWritten += n
        } else if n < 0 {
          let err = errno
          if err == EINTR {
            continue
          } else if err == EAGAIN || err == EWOULDBLOCK {
            var pfd = pollfd(fd: currentFD, events: Int16(POLLOUT), revents: 0)
            let pr = poll(&pfd, 1, 1000)
            if pr <= 0 {
              throw SerialPortError.writeFailed(code: ETIMEDOUT)
            }
          } else {
            throw SerialPortError.writeFailed(code: err)
          }
        } else {
          break
        }
      }
    }
    return totalWritten
  }

  func close() {
    lock.lock()
    let currentFD = fd
    let wRead = wakeReadFD
    let wWrite = wakeWriteFD
    let thread = readThread
    stopRequested = true
    fd = -1
    wakeReadFD = -1
    wakeWriteFD = -1
    readThread = nil
    lock.unlock()

    if wWrite >= 0 {
      var byte: UInt8 = 1
      _ = Darwin.write(wWrite, &byte, 1)
      Darwin.close(wWrite)
    }
    // 先等读线程从 poll() 退出，再关闭串口 fd，避免 macOS 并发 close/poll 竞态
    if let t = thread, t != Thread.current {
      var waited = 0
      while !t.isFinished && waited < 100 {
        usleep(2000)
        waited += 1
      }
    }
    if currentFD >= 0 {
      Darwin.close(currentFD)
    }
    if wRead >= 0 {
      Darwin.close(wRead)
    }
  }

  private func readLoop(serialFD: Int32, wakeFD: Int32) {
    var buffer = [UInt8](repeating: 0, count: 4096)

    while true {
      lock.lock()
      let stopped = stopRequested || (fd != serialFD)
      lock.unlock()
      if stopped { break }

      var pfds = [
        pollfd(fd: serialFD, events: Int16(POLLIN), revents: 0),
        pollfd(fd: wakeFD, events: Int16(POLLIN), revents: 0),
      ]
      let nfds: nfds_t = wakeFD >= 0 ? 2 : 1
      let ret = poll(&pfds, nfds, 100)

      if ret < 0 {
        if errno == EINTR { continue }
        notifyUnexpectedDisconnect("串口读取出错：\(String(cString: strerror(errno)))")
        break
      }
      if ret == 0 {
        continue
      }
      if nfds == 2 && (pfds[1].revents & Int16(POLLIN)) != 0 {
        break
      }

      let revents = pfds[0].revents
      if (revents & Int16(POLLIN)) != 0 {
        var didReadAny = false
        while true {
          let n = Darwin.read(serialFD, &buffer, buffer.count)
          if n > 0 {
            didReadAny = true
            let chunk = Data(bytes: buffer, count: n)
            onReceive?(chunk)
          } else if n == 0 {
            if didReadAny {
              break
            }
            notifyUnexpectedDisconnect("串口连接已断开（设备已拔出）")
            return
          } else {
            let err = errno
            if err == EAGAIN || err == EWOULDBLOCK {
              break
            } else if err == EINTR {
              continue
            } else {
              lock.lock()
              let wasStopped = stopRequested
              lock.unlock()
              if !wasStopped {
                notifyUnexpectedDisconnect("串口已断开：\(String(cString: strerror(err)))")
              }
              return
            }
          }
        }
      }

      if (revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
        lock.lock()
        let wasStopped = stopRequested
        lock.unlock()
        if !wasStopped {
          notifyUnexpectedDisconnect("串口设备已断开连接")
        }
        break
      }
    }
  }

  private func notifyUnexpectedDisconnect(_ reason: String) {
    lock.lock()
    let wasStopped = stopRequested
    stopRequested = true
    if fd >= 0 {
      Darwin.close(fd)
      fd = -1
    }
    lock.unlock()
    if !wasStopped {
      onDisconnect?(reason)
    }
  }

  private func standardSpeed(_ baud: Int) -> speed_t? {
    switch baud {
    case 300: return speed_t(B300)
    case 600: return speed_t(B600)
    case 1200: return speed_t(B1200)
    case 2400: return speed_t(B2400)
    case 4800: return speed_t(B4800)
    case 9600: return speed_t(B9600)
    case 19200: return speed_t(B19200)
    case 38400: return speed_t(B38400)
    case 57600: return speed_t(B57600)
    case 115200: return speed_t(B115200)
    case 230400: return speed_t(B230400)
    default: return nil
    }
  }
}
