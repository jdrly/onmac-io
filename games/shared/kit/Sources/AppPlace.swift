#if canImport(AppKit)
import AppKit
#else
import Foundation
import Glibc
#endif

enum AppPlace: Equatable {
  case fine
  case translocated
  case diskImage
  case temporary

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
    #if os(Linux)
    var volume = statvfs()
    guard statvfs(path, &volume) == 0 else { return false }
    return volume.f_flag & UInt(ST_RDONLY) != 0
    #else
    var volume = statfs()
    guard statfs(path, &volume) == 0 else { return false }
    return volume.f_flags & UInt32(MNT_RDONLY) != 0
    #endif
  }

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

  #if canImport(AppKit)
  @MainActor static func checkAtStart(appName: String, isTestMode: Bool = false) -> Bool {
    guard !isTestMode else { return true }
    guard let message = verdict(for: Bundle.main.bundlePath).message(appName: appName) else { return true }
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Move \(appName) to Applications first"
    alert.informativeText = message
    alert.addButton(withTitle: "Quit")
    alert.runModal()
    return false
  }
  #endif
}
