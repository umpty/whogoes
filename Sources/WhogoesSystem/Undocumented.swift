/// The parts of macOS that Apple does not document. Each is looked up while whogoes runs, and can be missing in another
/// version. Tests switch them off one by one.
package struct Undocumented: Sendable {
  /// The framework that tells about connections at once. Without it all programs are looked at with `nettop`, so short
  /// connections are missed, and what was carried after the last look.
  package var statistics = true
  /// The call that names the application behind a service. Without it the process that started another one is named.
  package var responsible = true
  /// The call that tells which code a process runs, and who signed it. Without it a process can only be asked while it
  /// runs, so one that ended at once has an unknown signature.
  package var signer = true

  package init(statistics: Bool = true, responsible: Bool = true, signer: Bool = true) {
    self.statistics = statistics
    self.responsible = responsible
    self.signer = signer
  }
}
