import AppKit
import ApplicationServices

// Prints what the messages of macOS on the screen say. With "allow", it first answers the question whether we may send them.
func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
  var found: CFTypeRef?
  AXUIElementCopyAttributeValue(element, name as CFString, &found)
  return found
}
func text(_ element: AXUIElement) -> String {
  [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
    .compactMap { value(element, $0) as? String }.filter { !$0.isEmpty }.joined(separator: " | ")
}
func actions(_ element: AXUIElement) -> [String] {
  var found: CFArray?
  AXUIElementCopyActionNames(element, &found)
  return found as? [String] ?? []
}
func all(_ element: AXUIElement) -> [AXUIElement] {
  [element] + (value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).flatMap(all)
}
func shown() -> [AXUIElement] {
  NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui")
    .map { AXUIElementCreateApplication($0.processIdentifier) }
    .flatMap { value($0, kAXWindowsAttribute) as? [AXUIElement] ?? [] }.flatMap(all)
}
func perform(_ word: String, on elements: [AXUIElement]) -> Bool {
  for element in elements {
    // An own action is named "Name:Allow", with its target on the lines below.
    if let action = actions(element).first(where: { $0.hasPrefix("Name:\(word)\n") }) {
      return AXUIElementPerformAction(element, action as CFString) == .success
    }
    if text(element) == word {
      return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }
  }
  return false
}
func print(_ elements: [AXUIElement]) {
  for element in elements {
    let role = value(element, kAXRoleAttribute) as? String ?? ""
    let own = actions(element).map { $0.split(separator: "\n").first.map(String.init) ?? "" }
    print("\(role) \(text(element)) \(own)")
  }
}

guard AXIsProcessTrusted() else {
  print("no permission to look")
  exit(1)
}
if CommandLine.arguments.dropFirst().first == "allow" {
  let alert = shown().filter { text($0).contains("whogoes") }.flatMap(all)
  print(alert)
  if !perform("Allow", on: alert) {
    print("options: \(perform("Options", on: alert))")
    sleep(2)
    print("allow: \(perform("Allow", on: shown()))")
  }
  sleep(2)
}
print("--- on the screen")
print(shown())
