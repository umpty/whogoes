import AppKit
import SwiftUI
import Testing

/// Views drawn into files without a screen.
@MainActor
enum Pictures {
  static let folder = ProcessInfo.processInfo.environment["WHOGOES_PICTURES"]

  /// Draws `view` in a window that is never shown, and writes it to the directory in `WHOGOES_PICTURES`, if any.
  @discardableResult
  static func draw(
    _ view: some View, _ name: String, size: CGSize? = nil, isDark: Bool
  ) throws -> NSBitmapImageRep {
    let controller = NSHostingController(rootView: view)
    let window = NSWindow(contentViewController: controller)
    window.isReleasedWhenClosed = false
    window.styleMask = .borderless
    window.setContentSize(size ?? controller.view.fittingSize)
    return try draw(window, name, isDark: isDark, hasToolbar: false)
  }

  @discardableResult
  static func draw(_ window: NSWindow, _ name: String, isDark: Bool, hasToolbar: Bool = true) throws
    -> NSBitmapImageRep
  {
    window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    // SAFETY: the window holds its views until the end of this function.
    let frame = unsafe window.contentView?.superview
    let shown = try #require(hasToolbar ? frame : window.contentView)
    shown.layoutSubtreeIfNeeded()
    // SwiftUI fills its lists in later turns of the run loop.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
    shown.layoutSubtreeIfNeeded()
    let picture = try #require(shown.bitmapImageRepForCachingDisplay(in: shown.bounds))
    let background = try #require(NSGraphicsContext(bitmapImageRep: picture))
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = background
      NSColor.windowBackgroundColor.setFill()
      shown.bounds.fill()
      NSGraphicsContext.restoreGraphicsState()
      shown.cacheDisplay(in: shown.bounds, to: picture)
    }
    if let folder {
      let data = try #require(picture.representation(using: .png, properties: [:]))
      try data.write(
        to: URL(filePath: folder).appending(path: "\(name)-\(isDark ? "dark" : "light").png"))
    }
    return picture
  }
}
