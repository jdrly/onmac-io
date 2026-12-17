import AppKit
import Combine
import Sparkle

final class FirstStartUpdateEvents: NSObject, SPUUpdaterDelegate, @unchecked Sendable {
  var found: @Sendable (String) -> Void = { _ in }
  var notFound: @Sendable () -> Void = {}
  var finished: @Sendable (Error?) -> Void = { _ in }
  private var answered = false

  func reset() {
    answered = false
  }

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
final class FirstStartUpdateState: ObservableObject {
  @Published fileprivate(set) var discoveredVersion: String?
  @Published fileprivate(set) var checking = false
  @Published var offerDismissed = false
}

@MainActor
enum FirstStartUpdates {
  static let state = FirstStartUpdateState()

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

  private static func readMarkerVersion() -> String? {
    guard let marker, let raw = try? String(contentsOf: marker, encoding: .utf8) else { return nil }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  static var availableVersion: String? {
    readMarkerVersion() ?? state.discoveredVersion
  }

  static var broughtForAnUpdate: Bool {
    !(ProcessInfo.processInfo.environment["APPLAUNCHER_WINDOW_IF"] ?? "").isEmpty
  }

  static var hasPendingOffer: Bool {
    !state.offerDismissed && (availableVersion != nil || broughtForAnUpdate)
  }

  static func dismissOffer() {
    state.offerDismissed = true
  }

  private nonisolated static func end(_ code: Int32, _ line: String) -> Never {
    print(line)
    exit(code)
  }

  static func check() -> Never {
    NSApplication.shared.setActivationPolicy(.prohibited)
    guard hasFeed else { end(2, "no feed: this build has no SUFeedURL and SUPublicEDKey") }
    guard let marker = Self.marker else { end(2, "no marker: QOM_UPDATE_AVAILABLE is not set (the launcher's env line)") }

    let events = FirstStartUpdateEvents()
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
  private static let events = FirstStartUpdateEvents()
  private static var silentProbeActive = false

  private static func started() -> SPUStandardUpdaterController? {
    guard hasFeed else { return nil }
    if controller == nil {
      controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: events, userDriverDelegate: nil)
    }
    return controller
  }

  static func windowOpened() {
    if let version = readMarkerVersion() {
      state.discoveredVersion = version
    }
    guard broughtForAnUpdate, availableVersion == nil, !silentProbeActive, let controller = started() else {
      return
    }
    silentProbeActive = true
    state.checking = true
    events.reset()
    events.found = { version in
      Task { @MainActor in
        guard FirstStartUpdates.silentProbeActive else { return }
        FirstStartUpdates.silentProbeActive = false
        FirstStartUpdates.state.checking = false
        FirstStartUpdates.state.discoveredVersion = version
      }
    }
    events.notFound = {
      Task { @MainActor in
        guard FirstStartUpdates.silentProbeActive else { return }
        FirstStartUpdates.silentProbeActive = false
        FirstStartUpdates.state.checking = false
        if FirstStartUpdates.readMarkerVersion() == nil {
          FirstStartUpdates.state.discoveredVersion = nil
          FirstStartUpdates.state.offerDismissed = true
        }
      }
    }
    events.finished = { _ in
      Task { @MainActor in
        guard FirstStartUpdates.silentProbeActive else { return }
        FirstStartUpdates.silentProbeActive = false
        FirstStartUpdates.state.checking = false
      }
    }
    controller.updater.checkForUpdateInformation()
  }

  static func checkNow() {
    silentProbeActive = false
    state.checking = false
    events.found = { _ in }
    events.notFound = {}
    events.finished = { _ in }
    started()?.checkForUpdates(nil)
  }
}
