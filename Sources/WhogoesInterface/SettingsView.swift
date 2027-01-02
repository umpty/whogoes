package import SwiftUI

package struct SettingsView: View {
  @Bindable private var preferences: Preferences
  private let owners: String?
  private let removeAll: () -> Void
  @State private var isAsking = false

  package init(preferences: Preferences, owners: String? = nil, removeAll: @escaping () -> Void) {
    self.preferences = preferences
    self.owners = owners
    self.removeAll = removeAll
  }

  package var body: some View {
    Form {
      Section {
        Toggle(
          "Open at Login",
          isOn: Binding {
            preferences.opensAtLogin
          } set: {
            preferences.setOpensAtLogin($0)
          })
        if let problem = preferences.loginProblem { Problem(text: problem) }
        Toggle("Show Speed in Menu Bar", isOn: $preferences.showsRates)
        Toggle("Tell About New Programs", isOn: $preferences.tellsAboutNew)
        if let problem = preferences.messageProblem { Problem(text: problem) }
        Toggle("Look Up Names of Addresses", isOn: $preferences.looksUpNames)
      }
      Section {
        Picker("Keep History", selection: $preferences.keeping) {
          ForEach(Keeping.allCases, id: \.self) { Text($0.label) }
        }
        LabeledContent("History") {
          Button("Delete\u{2026}", role: .destructive) { isAsking = true }
        }
      }
      if let owners {
        Section { LabeledContent("Owners of Addresses", value: Words.day(owners)) }
      }
    }
    .formStyle(.grouped)
    .frame(width: Theme.Size.settings)
    .fixedSize(horizontal: false, vertical: true)
    .confirmationDialog("Delete the whole history?", isPresented: $isAsking) {
      Button("Delete", role: .destructive, action: removeAll)
    }
  }
}
