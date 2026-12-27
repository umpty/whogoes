import AppKit

/// The menus of the windows. They are not in sight while only the icon is, but their keys always work.
@MainActor
enum MainMenu {
  static func make(target: ApplicationDelegate) -> NSMenu {
    let main = NSMenu()
    func add(_ title: String, _ items: [NSMenuItem]) {
      let menu = NSMenu(title: title)
      menu.items = items
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.submenu = menu
      main.addItem(item)
    }
    func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
      NSMenuItem(title: title, action: action, keyEquivalent: key)
    }
    func own(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
      let item = item(title, action, key)
      item.target = target
      return item
    }
    add(
      "whogoes",
      [
        item("About whogoes", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
        .separator(),
        own("Settings\u{2026}", #selector(ApplicationDelegate.openSettings), ","),
        .separator(),
        item("Hide whogoes", #selector(NSApplication.hide(_:)), "h"),
        item("Quit whogoes", #selector(NSApplication.terminate(_:)), "q"),
      ])
    add(
      "Edit",
      [
        item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
        item("Paste", #selector(NSText.paste(_:)), "v"),
        item("Select All", #selector(NSText.selectAll(_:)), "a"), .separator(),
        own("Find", #selector(ApplicationDelegate.find), "f"),
      ])
    add(
      "Window",
      [
        own("Connections", #selector(ApplicationDelegate.openWindow), "0"),
        item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        item("Close", #selector(NSWindow.performClose(_:)), "w"),
      ])
    return main
  }
}
