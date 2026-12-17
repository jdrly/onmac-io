// The update side of a native game's own app (Quake, Quake II). Such an app has no window of
// its own while it is played: the launcher becomes the game. So an update is looked for beside
// the game and offered before it, never over it (glmt/host/README.md, "What a start does beside
// the game"). The launcher's three lines in a bundle with a feed:
//
//   env QOM_UPDATE_AVAILABLE=<a file in the user's Caches>     the marker
//   window-if ${QOM_UPDATE_AVAILABLE}                           the window comes when it exists
//   daily <stamp>|FirstStart --check-updates                    at most once a day, beside the game
//
// This file is the program's two halves of that:
//
// FirstStart --check-updates   asks the feed, without a window, a Dock icon or a sound, and
//   leaves the marker (one line, the version that is offered) when there is an update, or takes
//   a stale marker away when there is none. Nothing is downloaded but the feed, nothing is
//   offered. It ends by itself in 12 seconds at the latest (the launcher ends it after 15). It
//   prints one line and ends with 0 (an update, or none), 1 (the feed could not be asked) or
//   2 (this build has no feed, or the launcher gave no marker).
//
// The window, when the launcher brought it for the marker (APPLAUNCHER_WINDOW_IF is set then, and
// the launcher has removed the file already): Sparkle is started and shows its own offer over
// the first-start window. Install and Relaunch replaces the app and starts it again; anything
// else leaves the window, and Play goes on to the game. The app's menu has Check for Updates…
// for asking by hand.
//
// Sparkle's own schedule is never used (the daily line is the schedule), and it never asks
// whether it may check. A version the person chose to skip is not found by either check that
// runs by itself; Check for Updates… finds it again, as Sparkle has it.

import AppKit
import Sparkle

// What Sparkle reports, handed on as closures. Not bound to the main actor: Sparkle calls on
// the main thread, and what the closures do here (a file, a line, the process's end) needs none.
final class FirstStartUpdateEvents: NSObject, SPUUpdaterDelegate {
  var found: (String) -> Void = { _ in }
  var notFound: () -> Void = {}
  var finished: (Error?) -> Void = { _ in }

  // the launcher's daily line is the schedule: Sparkle is never to ask for one of its own
  func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }
  func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) { found(item.displayVersionString) }
  func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) { notFound() }
  func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) { finished(error) }

  // The four above by the names Sparkle calls them with. A method here whose Swift name does
  // not come out as one of these would compile and never be called: this is looked at when
  // the program runs (`missing`), so that a wrong name fails loudly and not as an update
  // nobody is ever told about.
  static let expected = [
    "updaterShouldPromptForPermissionToCheckForUpdates:",
    "updater:didFindValidUpdate:",
    "updaterDidNotFindUpdate:error:",
    "updater:didFinishUpdateCycleForUpdateCheck:error:",
  ]
  var missing: [String] { Self.expected.filter { !responds(to: NSSelectorFromString($0)) } }
}

@MainActor
enum FirstStartUpdates {
  // A build has updates when its bundle names a feed and the feed's key
  static var hasFeed: Bool {
    let info = Bundle.main
    let feed = info.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
    let key = info.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    return !feed.isEmpty && !key.isEmpty
  }

  // The marker: where the launcher's env line says
  static var marker: URL? {
    guard let path = ProcessInfo.processInfo.environment["QOM_UPDATE_AVAILABLE"], path.hasPrefix("/") else { return nil }
    return URL(fileURLWithPath: path)
  }

  // The launcher brought the window because the marker was there
  static var broughtForAnUpdate: Bool {
    !(ProcessInfo.processInfo.environment["APPLAUNCHER_WINDOW_IF"] ?? "").isEmpty
  }

  // MARK: FirstStart --check-updates

  static func check() -> Never {
    // before anything else of AppKit: no Dock icon, no window, nothing that takes the focus
    // from the game this runs beside. A program with this policy cannot put a window up, so
    // not even an alert of Sparkle's own could come over the game.
    NSApplication.shared.setActivationPolicy(.prohibited)
    func end(_ code: Int32, _ line: String) -> Never {
      print(line)
      exit(code)
    }
    guard hasFeed else { end(2, "no feed: this build has no SUFeedURL and SUPublicEDKey") }
    guard let marker = Self.marker else { end(2, "no marker: QOM_UPDATE_AVAILABLE is not set (the launcher's env line)") }

    let events = FirstStartUpdateEvents()
    let missing = events.missing
    guard missing.isEmpty else { end(4, "internal: Sparkle would never call \(missing.joined(separator: ", "))") }
    // whatever becomes of the main thread, the process ends: the launcher allows 15 seconds
    let limit = DispatchSource.makeTimerSource(queue: .global(qos: .background))
    limit.schedule(deadline: .now() + 12)
    limit.setEventHandler { @Sendable in
      print("failed: no answer from the feed in 12 seconds")
      exit(1)
    }
    limit.resume()

    var answered = false
    events.found = { version in
      answered = true
      do {
        try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (version + "\n").write(to: marker, atomically: true, encoding: .utf8)
        end(0, "update \(version)")
      } catch {
        end(1, "failed: update \(version), and the marker could not be written: \(error.localizedDescription)")
      }
    }
    events.notFound = {
      answered = true
      try? FileManager.default.removeItem(at: marker)   // (one left from before an update by other means)
      end(0, "none")
    }
    events.finished = { error in
      guard !answered else { return }
      end(1, "failed: \(error?.localizedDescription ?? "the check ended without an answer")")
    }
    // The controller starts the updater. Before the main run loop turns once more, the probe
    // takes the place of the cycle Sparkle would start by itself (its schedule, its question).
    let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: events, userDriverDelegate: nil)
    // (the updater holds its delegate weakly, and nothing else holds the other two)
    kept = [controller, events, limit]
    controller.updater.checkForUpdateInformation()
    while true { _ = RunLoop.main.run(mode: .default, before: .distantFuture) }
  }
  private static var kept: [Any] = []

  // MARK: The window

  private static var controller: SPUStandardUpdaterController?
  private static let events = FirstStartUpdateEvents()

  private static func started() -> SPUStandardUpdaterController? {
    guard hasFeed else { return nil }
    if controller == nil {
      controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: events, userDriverDelegate: nil)
    }
    return controller
  }

  // When the window comes up: the offer, if an update is why the window is here. A check that
  // finds nothing, or cannot ask, says nothing: the window is there and Play goes on.
  static func windowOpened() {
    guard broughtForAnUpdate, controller == nil, let controller = started() else { return }
    controller.updater.checkForUpdatesInBackground()
  }

  // Check for Updates… in the app's menu: Sparkle's own check, with its "up to date" too
  static func checkNow() {
    started()?.checkForUpdates(nil)
  }
}
