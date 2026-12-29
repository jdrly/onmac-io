import Foundation
#if canImport(AppKit)
import AppKit
#endif

@MainActor
final class LauncherSession {
  private var session = applauncher_session()
  private var heldUpdate: (@MainActor () -> Void)?

  var busy: Bool { session.child != 0 }
  var playing: Bool { applauncher_playing(&session) != 0 }

  func launch(game: URL) throws {
    let code = applauncher_start(&session, game.path, CommandLine.unsafeArgv)
    if code != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
  }

  #if canImport(AppKit)
  func focus() -> Bool {
    let pid = applauncher_playing(&session)
    guard pid > 0, let app = NSRunningApplication(processIdentifier: pid) else { return false }
    NSApp?.yieldActivation(to: app)
    return app.activate(from: .current)
  }
  #endif

  func end() throws {
    let code = applauncher_end(&session)
    if code != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
  }

  func offerUpdate(_ show: @escaping @MainActor () -> Void) {
    if busy { heldUpdate = show } else { show() }
  }

  func poll() -> Int32? {
    guard busy, applauncher_poll(&session) == 0 else { return nil }
    let status = session.status
    let show = heldUpdate
    heldUpdate = nil
    show?()
    return status
  }
}
