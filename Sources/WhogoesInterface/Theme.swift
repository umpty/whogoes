import SwiftUI

/// Every size and colour of the interface that is not one of the system.
enum Theme {
  enum Space {
    static let tiny: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let wide: CGFloat = 24
  }

  enum Size {
    static let icon: CGFloat = 20
    static let largeIcon: CGFloat = 40
    static let row: CGFloat = 32
    static let panel: CGFloat = 320
    static let panelRows = 8
    static let settings: CGFloat = 440
    static let sidebar = (least: CGFloat(216), usual: CGFloat(264), most: CGFloat(400))
    static let least = CGSize(width: 720, height: 400)
    static let amount: CGFloat = 72
    static let search: CGFloat = 200
  }

  static let figures = Font.body.monospacedDigit()
  static let smallFigures = Font.callout.monospacedDigit()
  /// Orange that can be read as text, on light and on dark.
  static let warning = Color(
    nsColor: NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(srgbRed: 1, green: 0.66, blue: 0.3, alpha: 1)
        : NSColor(srgbRed: 0.62, green: 0.3, blue: 0, alpha: 1)
    })
}
