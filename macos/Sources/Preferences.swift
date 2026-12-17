import AppKit

extension Dashboard {
  private var preferenceKey: String { "monitorSettings" }

  func loadPreferences() {
    guard usePrefs, let d = defaults.dictionary(forKey: preferenceKey) else { return }
    if let mode = d["protocol"] as? String, let value = ProtocolMode(rawValue: mode) {
      m.mode = value
    }
    if let rate = d["baud"] as? Int, rates.contains(rate) { m.config.baudRate = rate }
    if let limit = d["limit"] as? Int, limits.contains(limit) { m.limit = limit }
    if let range = d["range"] as? Double, ranges.contains(range) { m.range = range }
    if let enabled = d["enabled"] as? [Bool], enabled.count == names.count {
      m.enabled = enabled
    }
    m.auto = d["auto"] as? Bool ?? true
    m.little = d["little"] as? Bool ?? false
    m.bigFloat = d["bigFloat"] as? Bool ?? false
    showSystem = d["system"] as? Bool ?? false
    if d["plus"] as? Bool == true { scene.arms.eulerAngles.y = 0 }
    if let signs = d["signs"] as? [Double], signs.count == 3, signs.allSatisfy({ abs($0) == 1 }) {
      scene.signs = signs
    }
    if let visibility = d["visibility"] as? [Bool] {
      for (node, visible) in zip(
        [scene.reference, scene.local, scene.grid], visibility)
      {
        node.isHidden = !visible
      }
      if visibility.count == 4 { scene.showRotors = visibility[3] }
    }
  }

  func savePreferences() {
    guard usePrefs else { return }
    let d: [String: Any] = [
      "protocol": m.mode.rawValue, "baud": m.config.baudRate, "limit": m.limit,
      "range": m.range, "auto": m.auto, "little": m.little, "bigFloat": m.bigFloat,
      "enabled": m.enabled,
      "system": showSystem, "plus": scene.arms.eulerAngles.y == 0, "signs": scene.signs,
      "visibility": [scene.reference, scene.local, scene.grid].map { !$0.isHidden } + [scene.showRotors],
    ]
    defaults.set(d, forKey: preferenceKey)
  }
}
