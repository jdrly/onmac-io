import AppKit
import Combine
import Sparkle

final class FirstStartUpdateEvents: NSObject, SPUUpdaterDelegate {
  var found: (String) -> Void = { _ in }
  var notFound: () -> Void = {}
  var finished: (Error?) -> Void = { _ in }

  func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }
  func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) { found(item.displayVersionString) }
  func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) { notFound() }
  func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) { finished(error) }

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
  @Published var offeredVersion: String?
  @Published var checking = false
  @Published var offerDismissed = false

  var showOffer: Bool {
    !offerDismissed && (offeredVersion != nil || checking)
  }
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

  static let answerSeconds = 12

  static var answerLimit: Int {
    guard let value = ProcessInfo.processInfo.environment["QOM_UPDATE_TIMEOUT"].flatMap({ Int($0) }),
          (1...answerSeconds).contains(value) else { return answerSeconds }
    return value
  }

  static var broughtForAnUpdate: Bool {
    !(ProcessInfo.processInfo.environment["APPLAUNCHER_WINDOW_IF"] ?? "").isEmpty
  }

  static func check() -> Never {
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
    let limit = DispatchSource.makeTimerSource(queue: .global(qos: .background))
    let seconds = answerLimit
    limit.schedule(deadline: .now() + .seconds(seconds))
    limit.setEventHandler { @Sendable in
      print("failed: no answer from the feed in \(seconds) seconds")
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
      try? FileManager.default.removeItem(at: marker)
      end(0, "none")
    }
    events.finished = { error in
      guard !answered else { return }
      end(1, "failed: \(error?.localizedDescription ?? "the check ended without an answer")")
    }
    let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: events, userDriverDelegate: nil)
    kept = [controller, events, limit]
    controller.updater.checkForUpdateInformation()
    while true { _ = RunLoop.main.run(mode: .default, before: .distantFuture) }
  }
  private static var kept: [Any] = []

  private static var controller: SPUStandardUpdaterController?
  private static let events = FirstStartUpdateEvents()

  private static func started() -> SPUStandardUpdaterController? {
    guard hasFeed else { return nil }
    if controller == nil {
      controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: events, userDriverDelegate: nil)
    }
    return controller
  }

  static func windowOpened() {
    guard hasFeed else { return }
    if let marker, let raw = try? String(contentsOf: marker, encoding: .utf8) {
      let version = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if !version.isEmpty {
        state.offeredVersion = version
        return
      }
    }
    guard broughtForAnUpdate, controller == nil, let controller = started() else { return }
    state.checking = true
    events.found = { version in
      Task { @MainActor in
        state.offeredVersion = version
        state.checking = false
      }
    }
    events.notFound = {
      Task { @MainActor in
        state.offerDismissed = true
        state.checking = false
      }
    }
    events.finished = { _ in
      Task { @MainActor in state.checking = false }
    }
    controller.updater.checkForUpdateInformation()
  }

  static func checkNow() {
    guard !state.checking, let controller = started() else { return }
    state.offerDismissed = true
    events.notFound = {}
    events.found = { _ in }
    events.finished = { _ in }
    controller.checkForUpdates(nil)
  }
}
