import AppKit
import ApplicationServices

// Gives the window of a process a width, and measures the distances in its toolbar as it is on the screen.
guard CommandLine.arguments.count == 3, let process = pid_t(CommandLine.arguments[1]),
  let width = Double(CommandLine.arguments[2])
else {
  print("usage: toolbar <process> <width>")
  exit(2)
}
let application = AXUIElementCreateApplication(process)

func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
  var found: CFTypeRef?
  AXUIElementCopyAttributeValue(element, name as CFString, &found)
  return found
}
func children(_ element: AXUIElement) -> [AXUIElement] {
  value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}
func frame(_ element: AXUIElement) -> CGRect {
  // The frame has no name in the headers, but every element answers to it.
  guard let found = value(element, "AXFrame"), CFGetTypeID(found) == AXValueGetTypeID() else {
    return .zero
  }
  var frame = CGRect.zero
  AXValueGetValue(unsafeDowncast(found, to: AXValue.self), .cgRect, &frame)
  return frame
}
func text(_ element: AXUIElement, _ name: String) -> String {
  value(element, name) as? String ?? ""
}

guard AXIsProcessTrusted() else {
  print("no permission to look")
  exit(1)
}
guard let window = (value(application, kAXWindowsAttribute) as? [AXUIElement])?.first else {
  print("no window")
  exit(1)
}
var origin = CGPoint(x: 20, y: 60)
var size = CGSize(width: width, height: 600)
if let place = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) {
  AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, place)
  AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
}
sleep(2)
print("window \(frame(window))")

var parts: [(String, CGRect)] = []
func collect(_ element: AXUIElement) {
  let role = text(element, kAXRoleAttribute)
  if ["AXRadioGroup", "AXTextField", "AXButton", "AXStaticText", "AXTabGroup", "AXMenuButton"]
    .contains(role)
  {
    let name =
      [
        text(element, kAXDescriptionAttribute), text(element, kAXTitleAttribute),
        text(element, kAXSubroleAttribute),
      ]
      .first { !$0.isEmpty } ?? ""
    parts.append(("\(role) \(name)", frame(element)))
    return
  }
  children(element).forEach(collect)
}
for child in children(window) where text(child, kAXRoleAttribute) == "AXToolbar" { collect(child) }
parts.sort { $0.1.minX < $1.1.minX }
for (name, frame) in parts { print("\(name) from \(frame.minX) to \(frame.maxX)") }
guard parts.contains(where: { $0.0.hasPrefix("AXRadioGroup") || $0.0.hasPrefix("AXTabGroup") }),
  parts.count >= 2
else {
  print("parts are missing")
  exit(1)
}
let gaps = zip(parts, parts.dropFirst()).map { $1.1.minX - $0.1.maxX }
print("gaps \(gaps)")
let search = parts.first { $0.0.lowercased().contains("search") }
let isWide = search.map { !$0.0.hasPrefix("AXTextField") || $0.1.width >= 90 } ?? false
let isInside = parts.allSatisfy { $0.1.maxX <= frame(window).maxX }
print(gaps.allSatisfy { $0 >= 6 } && isWide && isInside ? "fits" : "does not fit")
