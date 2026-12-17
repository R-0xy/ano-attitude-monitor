import AppKit

// Newest first. Keep existing attributed runs and shift the reader's anchor only
// by the height of the rows actually prepended. Each record occupies three lines.
final class FrameLog {
  let scroll = NSScrollView(frame: NSRect(x: 146, y: 164, width: 1058, height: 306))
  let text = NSTextView()
  var paused = false
  var filter = LogFilter.all { didSet { invalidate() } }
  private var revision = -1
  private(set) var epoch = -1.0
  private var visible = [(id: Int, length: Int)]()
  private(set) var raw = Data()
  private let line: CGFloat = 17

  init() {
    scroll.hasVerticalScroller = true
    text.frame = scroll.contentView.bounds
    text.isEditable = false
    text.isSelectable = true
    text.isAutomaticLinkDetectionEnabled = false
    text.autoresizingMask = [.width]
    text.isVerticallyResizable = true
    text.textContainer?.widthTracksTextView = true
    text.backgroundColor = color(paper)
    scroll.documentView = text
  }

  func startSession(_ model: ANOViewModel) {
    epoch = model.epoch
    paused = false
    invalidate()
    update(model)
  }

  func invalidate() {
    revision = -1
    text.scroll(.zero)
  }

  func copy(to pasteboard: NSPasteboard = .general) -> String {
    let content = text.string
    guard !content.isEmpty else { return "日志为空" }
    pasteboard.clearContents()
    return pasteboard.setString(content, forType: .string) ? "已复制日志到剪贴板" : "复制日志失败"
  }

  func update(_ m: ANOViewModel) {
    guard !paused else { return }
    raw = m.raw
    guard revision != m.logRevision, let storage = text.textStorage else { return }
    let old = revision
    let rows = m.rows.reversed().filter { filter.matches($0.packet) }
    revision = m.logRevision
    let keep = rows.count - rows.prefix { $0.id > old }.count
    let fresh = rows.prefix(rows.count - keep)
    guard !fresh.isEmpty || keep != visible.count else { return }
    let prefix = NSMutableAttributedString()
    var entries = [(id: Int, length: Int)]()
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = line
    style.maximumLineHeight = line
    let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
    func add(_ s: String, _ c: Int) {
      prefix.append(
        NSAttributedString(
          string: s, attributes: [.font: font, .foregroundColor: color(c), .paragraphStyle: style]))
    }
    for row in fresh {
      let before = prefix.length
      let p = row.packet
      add(String(format: "%9.3f     ", row.t), muted)
      add(String(format: "0x%02X       ", Int(p.code)), blue)
      add(String(format: "%2d       ", p.size), muted)
      add(p.valid ? "OK     " : "ERR    ", p.valid ? 0x008060 : 0xcd343d)
      add(row.summary + "\n", ink)
      add(SerialCodec.formatHex(Data(p.raw)) + "\n\n", 0x526e8d)
      entries.append((row.id, prefix.length - before))
    }
    let y = scroll.contentView.bounds.minY
    let selection = text.selectedRange()
    let retained = visible.prefix(keep).reduce(0) { $0 + $1.length }
    visible = entries + visible.prefix(keep)
    storage.beginEditing()
    storage.deleteCharacters(in: NSRange(location: retained, length: storage.length - retained))
    storage.insert(prefix, at: 0)
    storage.endEditing()
    if selection.length > 0 && NSMaxRange(selection) <= retained {
      text.setSelectedRange(
        NSRange(location: selection.location + prefix.length, length: selection.length))
    }
    if let container = text.textContainer { text.layoutManager?.ensureLayout(for: container) }
    let target = y > 1 && keep > 0 ? y + line * 3 * CGFloat(fresh.count) : 0
    text.scroll(NSPoint(x: 0, y: target))
  }
}
