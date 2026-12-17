import Foundation

// Emit the Mac wire format for the host C++ decoder, without serial hardware.
for mode in [ProtocolMode.pry, .rpy, .v4] {
  for little in [false, true] {
    for big in [false, true] {
      for i in 0..<120 {
        let stream = Packet.demo(Double(i) / 20, mode: mode, little: little, bigFloat: big)
        FileHandle.standardOutput.write(stream)
      }
    }
  }
}
