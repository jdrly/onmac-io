import Foundation

@main
enum AppPlaceTests {
  static func main() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let app = root.appendingPathComponent("AppTranslocation/Test.app")
    try files.createDirectory(at: app, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let alias = root.appendingPathComponent("Alias.app")
    try files.createSymbolicLink(at: alias, withDestinationURL: app)

    precondition(AppPlace.verdict(for: alias.path, readOnly: true) == .translocated)
    precondition(AppPlace.verdict(for: root.path, readOnly: true) == .diskImage)
    precondition(!AppPlace.onReadOnlyVolume(root.path))
    precondition(AppPlace.verdict(for: root.path, temporary: root.deletingLastPathComponent().path) == .temporary)
    precondition(AppPlace.verdict(for: "/cache/Test.app", temporary: "/cache/", readOnly: false) == .temporary)
    precondition(AppPlace.verdict(for: "/cache2/Test.app", temporary: "/cache", readOnly: false) == .fine)
    precondition(AppPlace.fine.message(appName: "Test") == nil)
    for verdict in [AppPlace.translocated, .diskImage, .temporary] {
      precondition(verdict.message(appName: "Test")?.contains("Test") == true)
    }
    print("PASS AppPlace symlinks, verdict precedence, temporary boundaries and messages")
  }
}
