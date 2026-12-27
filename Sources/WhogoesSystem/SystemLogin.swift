import ServiceManagement

/// The entry of the application in the login items.
@MainActor
package enum SystemLogin {
  package static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

  package static func setEnabled(_ enabled: Bool) throws {
    if enabled {
      try SMAppService.mainApp.register()
    } else {
      try SMAppService.mainApp.unregister()
    }
  }
}
