// Where the app runs from. A start of a game leaves a process of the backend behind that needs
// the bundle to be there when the game ends, and an update replaces the bundle where it lies:
// neither works from a place macOS made up for one launch or from a disk image. An app that
// finds itself in such a place says so at its start and does nothing else.

import AppKit

enum AppPlace: Equatable {
  case fine
  case translocated   // Gatekeeper runs a downloaded app that was never moved from a random read-only place
  case diskImage      // opened straight from its disk image
  case temporary      // a folder the system empties

  // By the bundle's path, and whether its volume can be written (a mounted disk image cannot;
  // an external disk with an Applications folder of one's own can). Both can be handed in, so
  // that the rule can be checked without an app.
  static func verdict(for path: String, temporary: String = NSTemporaryDirectory(), readOnly: Bool? = nil) -> AppPlace {
    let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    func under(_ folder: String) -> Bool {
      let f = folder.hasSuffix("/") ? folder : folder + "/"
      return path.hasPrefix(f) || real.hasPrefix(f)
    }
    if path.contains("/AppTranslocation/") || real.contains("/AppTranslocation/") { return .translocated }
    if readOnly ?? onReadOnlyVolume(path) { return .diskImage }
    let system = URL(fileURLWithPath: temporary).resolvingSymlinksInPath().path
    if under(temporary) || under(system) || under("/tmp") || under("/private/tmp") || under("/private/var/folders") || under("/var/folders") {
      return .temporary
    }
    return .fine
  }

  static func onReadOnlyVolume(_ path: String) -> Bool {
    var volume = statfs()
    guard statfs(path, &volume) == 0 else { return false }
    return volume.f_flags & UInt32(MNT_RDONLY) != 0
  }

  // What the person is told, and nil where the place is fine
  func message(appName: String) -> String? {
    switch self {
    case .fine: return nil
    case .translocated:
      return "macOS is running \(appName) from a temporary copy, because it was opened where it was downloaded. Move \(appName) to the Applications folder in Finder, then open it from there."
    case .diskImage:
      return "\(appName) was opened on its disk image. Drag it to the Applications folder first, then open it from there."
    case .temporary:
      return "\(appName) is in a temporary folder that macOS empties. Move it to the Applications folder, then open it from there."
    }
  }

  // At the app's start: true when the app may go on. Otherwise the person was told and the app
  // should quit. (A build for trying things out is where its builder put it: not asked.)
  @MainActor static func checkAtStart(appName: String) -> Bool {
    guard PlatformGame.testRoot == nil else { return true }
    guard let message = verdict(for: Bundle.main.bundlePath).message(appName: appName) else { return true }
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Move \(appName) to Applications first"
    alert.informativeText = message
    alert.addButton(withTitle: "Quit")
    alert.runModal()
    return false
  }
}
