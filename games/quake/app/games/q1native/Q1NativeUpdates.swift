import AppKit
import Sparkle

final class Q1NativeUpdateEvents: NSObject, SPUUpdaterDelegate, @unchecked Sendable {
  var found: @Sendable (String) -> Void = { _ in }
  var notFound: @Sendable () -> Void = {}
  var finished: @Sendable (Error?) -> Void = { _ in }
  private var answered = false

  func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }

  func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
    answered = true
    found(item.displayVersionString)
  }

  func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
    answered = true
    notFound()
  }

  func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
    guard !answered else { return }
    finished(error)
  }

  static let expected = [
    "updaterShouldPromptForPermissionToCheckForUpdates:",
    "updater:didFindValidUpdate:",
    "updaterDidNotFindUpdate:error:",
    "updater:didFinishUpdateCycleForUpdateCheck:error:",
  ]

  var missing: [String] { Self.expected.filter { !responds(to: NSSelectorFromString($0)) } }
}

@MainActor
enum Q1NativeUpdates {
  static var hasFeed: Bool {
    let info = Bundle.main
    let feed = info.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
    let key = info.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    return !feed.isEmpty && !key.isEmpty
  }

  static var marker: URL? {
    guard let path = ProcessInfo.processInfo.environment["QOM_UPDATE_AVAILABLE"], path.hasPrefix("/") else { return nil }
    return URL(fileURLWithPath: path)
  }

  static var availableVersion: String? {
    guard let marker, let raw = try? String(contentsOf: marker, encoding: .utf8) else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  static var broughtForAnUpdate: Bool {
    !(ProcessInfo.processInfo.environment["APPLAUNCHER_WINDOW_IF"] ?? "").isEmpty
  }

  private nonisolated static func end(_ code: Int32, _ line: String) -> Never {
    print(line)
    exit(code)
  }

  static func check() -> Never {
    NSApplication.shared.setActivationPolicy(.prohibited)
    guard hasFeed else { end(2, "no feed: this build has no SUFeedURL and SUPublicEDKey") }
    guard let marker = Self.marker else { end(2, "no marker: QOM_UPDATE_AVAILABLE is not set") }

    let events = Q1NativeUpdateEvents()
    let missing = events.missing
    guard missing.isEmpty else { end(4, "internal: Sparkle would never call \(missing.joined(separator: ", "))") }

    let limit = DispatchSource.makeTimerSource(queue: .global(qos: .background))
    limit.schedule(deadline: .now() + 12)
    limit.setEventHandler { @Sendable in
      Self.end(1, "failed: no answer from the feed in 12 seconds")
    }
    limit.resume()

    events.found = { version in
      do {
        try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (version + "\n").write(to: marker, atomically: true, encoding: .utf8)
        Self.end(0, "update \(version)")
      } catch {
        Self.end(1, "failed: update \(version), and the marker could not be written: \(error.localizedDescription)")
      }
    }
    events.notFound = {
      try? FileManager.default.removeItem(at: marker)
      Self.end(0, "none")
    }
    events.finished = { error in
      Self.end(1, "failed: \(error?.localizedDescription ?? "the check ended without an answer")")
    }

    let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: events, userDriverDelegate: nil)
    kept = [controller, events, limit]
    controller.updater.checkForUpdateInformation()
    while true { _ = RunLoop.main.run(mode: .default, before: .distantFuture) }
  }

  private static var kept: [Any] = []
  private static var controller: SPUStandardUpdaterController?
  private static let events = Q1NativeUpdateEvents()

  private static func started() -> SPUStandardUpdaterController? {
    guard hasFeed else { return nil }
    if controller == nil {
      controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: events, userDriverDelegate: nil)
    }
    return controller
  }

  static func windowOpened() {
    guard broughtForAnUpdate, controller == nil, let controller = started() else { return }
    controller.updater.checkForUpdatesInBackground()
  }

  static func checkNow() {
    started()?.checkForUpdates(nil)
  }
}
