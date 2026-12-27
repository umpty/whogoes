import AppKit

/// The mark of the project in one colour, which macOS turns into that of the menu bar.
@MainActor
enum StatusIcon {
  private static let size = NSSize(width: 18, height: 18)

  static func make() -> NSImage {
    let image = NSImage(size: size, flipped: true) { _ in
      NSColor.black.setFill()
      for x in [2.5, 10.5] {
        NSBezierPath(ovalIn: NSRect(x: x, y: 2, width: 4.5, height: 4.5)).fill()
      }
      NSBezierPath(
        roundedRect: NSRect(x: 1, y: 11.5, width: 7, height: 2.5), xRadius: 1.25, yRadius: 1.25
      ).fill()
      let head = NSBezierPath()
      head.move(to: NSPoint(x: 6.5, y: 9))
      head.line(to: NSPoint(x: 12, y: 12.75))
      head.line(to: NSPoint(x: 6.5, y: 16.5))
      head.close()
      head.fill()
      NSBezierPath(
        roundedRect: NSRect(x: 13.5, y: 9, width: 2.5, height: 7.5), xRadius: 1.25, yRadius: 1.25
      ).fill()
      return true
    }
    image.isTemplate = true
    return image
  }
}
