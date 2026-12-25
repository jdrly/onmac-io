import AppKit
import Foundation
import SwiftUI

enum QLNativeArt {
  static let gameID = "quakelive"
  static let name = "Quake Live"
  static let depotCommand = "download_depot 282440 282441"
  static let steamConsoleURL = URL(string: "steam://open/console")!
  static let getSteamURL = URL(string: "https://store.steampowered.com/about/")!
  static let steamBundleID = "com.valvesoftware.steam"
  static let defaultPak00Size: Int64 = 962_052_238
  static let expectedBinPk3Size: Int64 = 1_381_099
  static let expectedWebPakSize: Int64 = 128_130_284
  static let unofficial = "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake Live is a trademark of id Software LLC."
}

struct QLNativeDepotSnapshot: Equatable, Sendable {
  var depotExists = false
  var pakBytes: Int64 = 0
  var pakExpected: Int64 = QLNativeArt.defaultPak00Size
  var pakMagicOK = false
  var pakStable = false
  var binPk3Bytes: Int64 = 0
  var binPk3MagicOK = false
  var binPk3Stable = false
  var webPakBytes: Int64 = 0
  var webPakMagicOK = false
  var webPakStable = false
  var hasTempFiles = false
  var pakOnlyStableSeconds: TimeInterval = 0
  var depotURL: URL? = nil

  var pakReady: Bool { pakBytes == pakExpected && pakMagicOK && pakStable && !hasTempFiles }
  var binPk3Ready: Bool { binPk3Bytes > 0 && binPk3MagicOK && binPk3Stable && !hasTempFiles }
  var webPakReady: Bool { webPakBytes > 0 && webPakMagicOK && webPakStable && !hasTempFiles }
  var allReady: Bool { pakReady && binPk3Ready && webPakReady }

  var pakFraction: Double {
    guard pakExpected > 0 else { return 0 }
    return min(max(Double(pakBytes) / Double(pakExpected), 0), 1)
  }

  var webPakFraction: Double {
    guard webPakBytes > 0 else { return 0 }
    if webPakReady { return 1 }
    return min(max(Double(webPakBytes) / Double(QLNativeArt.expectedWebPakSize), 0.04), 0.96)
  }

  var overallFraction: Double {
    let total = Double(pakExpected + QLNativeArt.expectedBinPk3Size + QLNativeArt.expectedWebPakSize)
    guard total > 0 else { return 0 }
    let clampedPak = min(pakBytes, pakExpected)
    let clampedBin = binPk3Ready ? QLNativeArt.expectedBinPk3Size : min(binPk3Bytes, QLNativeArt.expectedBinPk3Size)
    let clampedWeb = webPakReady ? QLNativeArt.expectedWebPakSize : min(webPakBytes, QLNativeArt.expectedWebPakSize)
    return min(max(Double(clampedPak + clampedBin + clampedWeb) / total, 0), 1)
  }
}

@MainActor
private final class QLNativeDepotWatcher {
  private struct CandidateState {
    var lastPakStamp: (Int64, TimeInterval)?
    var pakFirstStableAt: Date?
    var lastBinStamp: (Int64, TimeInterval)?
    var binFirstStableAt: Date?
    var lastWebStamp: (Int64, TimeInterval)?
    var webFirstStableAt: Date?
    var pakReadySince: Date?
  }

  private let depotURLs: [URL]
  private let expectedPakSize: Int64
  private let stabilitySeconds: TimeInterval
  private let onUpdate: @MainActor (QLNativeDepotSnapshot) -> Void

  private var pollTimer: Timer?
  private var fsSources: [DispatchSourceFileSystemObject] = []
  private var watchedPaths: Set<String> = []
  private var candidateStates: [String: CandidateState] = [:]

  init(
    depotURLs: [URL],
    expectedPakSize: Int64,
    stabilitySeconds: TimeInterval = LauncherWatchTiming.current.stability,
    onUpdate: @escaping @MainActor (QLNativeDepotSnapshot) -> Void
  ) {
    self.depotURLs = depotURLs
    self.expectedPakSize = expectedPakSize
    self.stabilitySeconds = stabilitySeconds
    self.onUpdate = onUpdate
  }

  func start() {
    stop()
    armFileSystemWatches()
    poll()
    pollTimer = Timer.scheduledTimer(withTimeInterval: LauncherWatchTiming.current.poll, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll() }
    }
  }

  func stop() {
    pollTimer?.invalidate()
    pollTimer = nil
    for source in fsSources {
      source.cancel()
    }
    fsSources.removeAll()
    watchedPaths.removeAll()
    candidateStates.removeAll()
  }

  isolated deinit {
    stop()
  }

  private func armFileSystemWatches() {
    let fm = FileManager.default
    for depotURL in depotURLs {
      var candidates: [URL] = [
        depotURL,
        depotURL.appendingPathComponent("baseq3"),
        depotURL.deletingLastPathComponent(),
        depotURL.deletingLastPathComponent().deletingLastPathComponent(),
      ]
      var walk = depotURL.deletingLastPathComponent()
      for _ in 0..<12 {
        if fm.fileExists(atPath: walk.path) {
          candidates.append(walk)
          break
        }
        let parent = walk.deletingLastPathComponent()
        if parent.path == walk.path { break }
        walk = parent
      }
      for url in candidates {
        let path = url.path
        guard !watchedPaths.contains(path), fm.fileExists(atPath: path) else { continue }
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { continue }
        let source = DispatchSource.makeFileSystemObjectSource(
          fileDescriptor: fd,
          eventMask: [.write, .extend, .rename, .delete, .attrib],
          queue: .main
        )
        source.setEventHandler { [weak self] in
          self?.armFileSystemWatches()
          self?.poll()
        }
        source.setCancelHandler {
          close(fd)
        }
        source.resume()
        fsSources.append(source)
        watchedPaths.insert(path)
      }
    }
  }

  private func poll() {
    armFileSystemWatches()
    let now = Date()
    var best = QLNativeDepotSnapshot(pakExpected: expectedPakSize)
    var hasBest = false
    for depotURL in depotURLs {
      let snap = pollCandidate(depotURL, now: now)
      if !hasBest || isBetter(snap, than: best) {
        best = snap
        hasBest = true
      }
    }

    let snapshot = best
    let onUpdate = self.onUpdate
    Task { @MainActor in
      onUpdate(snapshot)
    }
  }

  private func isBetter(_ candidate: QLNativeDepotSnapshot, than current: QLNativeDepotSnapshot) -> Bool {
    if candidate.allReady != current.allReady { return candidate.allReady }
    if candidate.pakReady != current.pakReady { return candidate.pakReady }
    if candidate.overallFraction != current.overallFraction { return candidate.overallFraction > current.overallFraction }
    if candidate.depotExists != current.depotExists { return candidate.depotExists }
    return false
  }

  private func pollCandidate(_ depotURL: URL, now: Date) -> QLNativeDepotSnapshot {
    let fm = FileManager.default
    let key = depotURL.path
    var state = candidateStates[key] ?? CandidateState()
    var snap = QLNativeDepotSnapshot(pakExpected: expectedPakSize)
    var isDir: ObjCBool = false
    snap.depotExists = fm.fileExists(atPath: depotURL.path, isDirectory: &isDir) && isDir.boolValue

    if snap.depotExists {
      snap.depotURL = depotURL
      snap.hasTempFiles = containsTempFiles(in: depotURL) || containsTempFiles(in: depotURL.appendingPathComponent("baseq3"))

      let pakURL = locateFile(named: "pak00.pk3", in: [depotURL.appendingPathComponent("baseq3"), depotURL])
      if let pakURL,
         let info = statInfo(pakURL) {
        snap.pakBytes = info.size
        snap.pakMagicOK = (info.size == expectedPakSize) && hasCompleteZip(pakURL, fileSize: info.size)
        if !snap.hasTempFiles && snap.pakMagicOK, let prev = state.lastPakStamp, prev.0 == info.size, prev.1 == info.mtime {
          if state.pakFirstStableAt == nil { state.pakFirstStableAt = now }
        } else {
          state.pakFirstStableAt = (!snap.hasTempFiles && snap.pakMagicOK) ? now : nil
        }
        state.lastPakStamp = (info.size, info.mtime)
        snap.pakStable = state.pakFirstStableAt.map { now.timeIntervalSince($0) >= stabilitySeconds } ?? false
      } else {
        state.lastPakStamp = nil
        state.pakFirstStableAt = nil
      }

      let binDir = pakURL?.deletingLastPathComponent() ?? depotURL.appendingPathComponent("baseq3")
      if let binURL = locateFile(named: "bin.pk3", in: [binDir]),
         let info = statInfo(binURL) {
        snap.binPk3Bytes = info.size
        snap.binPk3MagicOK = info.size >= 22 && hasCompleteZip(binURL, fileSize: info.size)
        if !snap.hasTempFiles && snap.binPk3MagicOK, let prev = state.lastBinStamp, prev.0 == info.size, prev.1 == info.mtime {
          if state.binFirstStableAt == nil { state.binFirstStableAt = now }
        } else {
          state.binFirstStableAt = (!snap.hasTempFiles && snap.binPk3MagicOK) ? now : nil
        }
        state.lastBinStamp = (info.size, info.mtime)
        snap.binPk3Stable = state.binFirstStableAt.map { now.timeIntervalSince($0) >= stabilitySeconds } ?? false
      } else {
        state.lastBinStamp = nil
        state.binFirstStableAt = nil
      }

      if let webURL = locateFile(named: "web.pak", in: [depotURL]),
         let info = statInfo(webURL) {
        snap.webPakBytes = info.size
        snap.webPakMagicOK = info.size > 0 && hasNonZeroHeader(webURL)
        if !snap.hasTempFiles && snap.webPakMagicOK, let prev = state.lastWebStamp, prev.0 == info.size, prev.1 == info.mtime {
          if state.webFirstStableAt == nil { state.webFirstStableAt = now }
        } else {
          state.webFirstStableAt = (!snap.hasTempFiles && snap.webPakMagicOK) ? now : nil
        }
        state.lastWebStamp = (info.size, info.mtime)
        snap.webPakStable = state.webFirstStableAt.map { now.timeIntervalSince($0) >= stabilitySeconds } ?? false
      } else {
        state.lastWebStamp = nil
        state.webFirstStableAt = nil
      }

      if snap.pakReady && !snap.allReady {
        if state.pakReadySince == nil { state.pakReadySince = now }
        snap.pakOnlyStableSeconds = now.timeIntervalSince(state.pakReadySince ?? now)
      } else {
        state.pakReadySince = nil
        snap.pakOnlyStableSeconds = 0
      }
      candidateStates[key] = state
    } else {
      candidateStates.removeValue(forKey: key)
    }

    return snap
  }

  private func locateFile(named target: String, in dirs: [URL]) -> URL? {
    let fm = FileManager.default
    let lower = target.lowercased()
    for dir in dirs {
      let direct = dir.appendingPathComponent(target)
      if fm.fileExists(atPath: direct.path) { return direct }
      if let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
        if let match = entries.first(where: { $0.lastPathComponent.lowercased() == lower }) {
          return match
        }
      }
    }
    return nil
  }

  private func containsTempFiles(in dir: URL) -> Bool {
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return false }
    return entries.contains { name in
      let low = name.lowercased()
      return low.hasSuffix(".part") || low.hasSuffix(".tmp") || low.hasSuffix(".download")
    }
  }

  private func statInfo(_ url: URL) -> (size: Int64, mtime: TimeInterval)? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? NSNumber,
          let date = attrs[.modificationDate] as? Date else { return nil }
    return (size.int64Value, date.timeIntervalSinceReferenceDate)
  }

  private func readFirstFour(_ url: URL) -> [UInt8]? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: 4), data.count == 4 else { return nil }
    return [UInt8](data)
  }

  private func hasCompleteZip(_ url: URL, fileSize: Int64) -> Bool {
    guard fileSize >= 22, let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
    let hb = [UInt8](head)
    guard hb[0] == 0x50 && hb[1] == 0x4B && hb[2] == 0x03 && hb[3] == 0x04 else { return false }
    let tailLen = min(fileSize, 65_557)
    let tailOffset = UInt64(fileSize - tailLen)
    do {
      try handle.seek(toOffset: tailOffset)
      guard let tail = try handle.read(upToCount: Int(tailLen)), tail.count >= 22 else { return false }
      let tb = [UInt8](tail)
      for i in stride(from: tb.count - 22, through: 0, by: -1) {
        if tb[i] == 0x50 && tb[i + 1] == 0x4B && tb[i + 2] == 0x05 && tb[i + 3] == 0x06 {
          return true
        }
      }
    } catch {
      return false
    }
    return false
  }

  private func hasNonZeroHeader(_ url: URL) -> Bool {
    guard let b = readFirstFour(url) else { return false }
    return (b[0] | b[1] | b[2] | b[3]) != 0
  }
}

enum QLNativeFrameCap: String, CaseIterable, Hashable {
  case config = "config"
  case fps125 = "125"
  case fps250 = "250"

  var label: String {
    switch self {
    case .config: return "Config"
    case .fps125: return "125"
    case .fps250: return "250"
    }
  }

  var launchArgs: String? {
    switch self {
    case .config: return nil
    case .fps125: return "+set com_maxfps 125"
    case .fps250: return "+set com_maxfps 250"
    }
  }
}

@MainActor
final class QLNativeOnboardingModel: ObservableObject {
  enum Source: String {
    case depot, steam, folder
  }

  enum SteamAppState: String, Equatable {
    case running, stopped, absent
  }

  enum Phase: Equatable {
    case choices
    case depotGuide
    case steamPrompt
  }

  @Published var status: [String: String]
  @Published var loaded: Bool
  @Published var choice: Source
  @Published var phase: Phase
  @Published var steamApp: SteamAppState
  @Published var depotSnapshot: QLNativeDepotSnapshot
  @Published var copiedFeedback = false
  @Published var openingSteam = false
  @Published var playing: Source?
  @Published var problem: String?
  @Published var metalHUD: Bool
  @Published var frameCap: QLNativeFrameCap
  @Published var skipLauncher: Bool
  @Published var debugLogging: Bool
  @Published private(set) var collectingLogs = false
  @Published var prefsProblem: String?
  @Published var configProblem: String?
  enum ConfigAction { case importing, applyingStarter }
  @Published private(set) var configAction: ConfigAction?
  @Published private(set) var using = false
  @Published private(set) var autoCloned = false
  @Published private(set) var looked: [String: String]?

  var copyToClipboard: (String) -> Void = { text in
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
  }
  var openURL: (URL) -> Bool = { url in
    NSWorkspace.shared.open(url)
  }
  var revealConfigFolder: (URL) -> Bool = { url in
    if !FileManager.default.fileExists(atPath: url.path) {
      try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    NSWorkspace.shared.activateFileViewerSelecting([url])
    return true
  }
  var revealFolder: (URL) -> Bool = { url in
    if !FileManager.default.fileExists(atPath: url.path) {
      try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    NSWorkspace.shared.activateFileViewerSelecting([url])
    return true
  }
  var openSteamApp: () -> Bool = {
    if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: QLNativeArt.steamBundleID) {
      let config = NSWorkspace.OpenConfiguration()
      config.activates = true
      NSWorkspace.shared.openApplication(at: appURL, configuration: config)
      return true
    }
    let fallback = URL(fileURLWithPath: "/Applications/Steam.app")
    if FileManager.default.fileExists(atPath: fallback.path) {
      let config = NSWorkspace.OpenConfiguration()
      config.activates = true
      NSWorkspace.shared.openApplication(at: fallback, configuration: config)
      return true
    }
    if let url = URL(string: "steam://") {
      return NSWorkspace.shared.open(url)
    }
    return false
  }
  var expectedPakSize: Int64 = QLNativeArt.defaultPak00Size
  var probeSteamApp: () -> SteamAppState = {
    let running = NSWorkspace.shared.runningApplications.contains { app in
      app.bundleIdentifier == QLNativeArt.steamBundleID ||
        app.executableURL?.lastPathComponent == "steam_osx"
    }
    if running { return .running }
    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: QLNativeArt.steamBundleID) != nil ||
       FileManager.default.fileExists(atPath: "/Applications/Steam.app") ||
       FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/Application Support/Steam/Steam.AppBundle") {
      return .stopped
    }
    return .absent
  }
  var activateWindow: @MainActor () -> Void = {
    NSApp?.activate(ignoringOtherApps: true)
    if let window = NSApp?.windows.first(where: { $0.isVisible && $0.canBecomeKey }) {
      window.orderFrontRegardless()
      if NSApp?.isActive == true {
        window.makeKey()
      }
    } else {
      NSApp?.windows.first(where: { $0.isVisible })?.orderFrontRegardless()
    }
  }
  var screenLimitProvider: @MainActor () -> String? = {
    QLNativeOnboardingModel.currentScreenLimit()
  }
  var presentCollectLogsResult: @MainActor (String?, String?) -> Void = { zip, problem in
    QLNativeOnboardingModel.showCollectLogsAlert(zip: zip, problem: problem)
  }

  private static let steamNotInstalledProblem = "Steam is not installed on this Mac. Install Steam first, then open Steam's console."

  private let script: URL?
  private let preview: Bool
  private var timer: Timer?
  private var copyResetTask: Task<Void, Never>?
  private var workspaceObservers: [NSObjectProtocol] = []
  private var watcher: QLNativeDepotWatcher?
  private var refreshing = false
  private var asked = 0
  private var verdictFrom: Int?
  private var openedOn: Source?
  private var autoCloneTriggered = false
  private var bypassSteamCheck = false
  private var prefsGeneration = 0
  private var pendingPrefUpdates: [String: String] = [:]
  private var prefsSaveTask: Task<Void, Never>?

  init(script: URL?) {
    self.script = script
    preview = false
    status = [:]
    loaded = false
    choice = .depot
    phase = .choices
    steamApp = .absent
    depotSnapshot = QLNativeDepotSnapshot(pakExpected: QLNativeArt.defaultPak00Size)
    metalHUD = false
    frameCap = .config
    skipLauncher = false
    debugLogging = false
  }

  init(
    status: [String: String],
    choice: Source? = nil,
    phase: Phase = .choices,
    steamApp: SteamAppState = .running,
    depotSnapshot: QLNativeDepotSnapshot = QLNativeDepotSnapshot(),
    copiedFeedback: Bool = false,
    openingSteam: Bool = false,
    using: Bool = false,
    autoCloned: Bool = false,
    importingConfig: Bool = false,
    collectingLogs: Bool = false,
    problem: String? = nil,
    configProblem: String? = nil,
    prefsProblem: String? = nil,
    openedOn: Source? = nil
  ) {
    script = nil
    preview = true
    self.status = status
    loaded = true
    self.choice = choice ?? Source(rawValue: status["source"] ?? "") ?? .depot
    self.phase = phase
    self.steamApp = steamApp
    self.depotSnapshot = depotSnapshot
    self.copiedFeedback = copiedFeedback
    self.openingSteam = openingSteam
    self.using = using
    self.autoCloned = autoCloned
    self.configAction = importingConfig ? .importing : nil
    self.collectingLogs = collectingLogs
    self.problem = problem
    self.configProblem = configProblem
    self.prefsProblem = prefsProblem
    self.openedOn = openedOn
    self.metalHUD = status["pref_metal_hud"] == "1"
    self.frameCap = QLNativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .config
    self.skipLauncher = status["pref_skip_launcher"] == "1"
    self.debugLogging = status["pref_debug_logging"] == "1"
  }

  private static var homeDirectoryPath: String {
    if let envHome = ProcessInfo.processInfo.environment["HOME"], !envHome.isEmpty {
      return envHome
    }
    return NSHomeDirectory()
  }

  private static var defaultSteamAppBundleDepotURL: URL {
    URL(fileURLWithPath: homeDirectoryPath)
      .appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_282440/depot_282441")
  }

  private static var defaultSteamLegacyDepotURL: URL {
    URL(fileURLWithPath: homeDirectoryPath)
      .appendingPathComponent("Library/Application Support/Steam/steamapps/content/app_282440/depot_282441")
  }

  var depotCandidateURLs: [URL] {
    if let env = ProcessInfo.processInfo.environment["QLN_STEAM_DEPOT"], !env.isEmpty {
      return [URL(fileURLWithPath: env)]
    }
    var raw: [URL] = []
    if let fromStatus = status["depot_dir"], !fromStatus.isEmpty {
      raw.append(URL(fileURLWithPath: fromStatus))
    }
    raw.append(Self.defaultSteamAppBundleDepotURL)
    raw.append(Self.defaultSteamLegacyDepotURL)
    var seen: Set<String> = []
    var unique: [URL] = []
    for url in raw {
      let key = url.standardizedFileURL.path
      if seen.insert(key).inserted {
        unique.append(url)
      }
    }
    return unique
  }

  var depotURL: URL {
    depotCandidateURLs.first ?? Self.defaultSteamAppBundleDepotURL
  }

  var depotState: String { status["depot"] ?? "absent" }
  var depotFound: Bool { depotState == "found" || status["depot_copied"] == "1" || (depotSnapshot.pakReady && depotSnapshot.binPk3Ready) }
  var bottleFound: Bool { status["steam"] == "found" }
  var bottleDir: String { status["steam_dir"] ?? "" }
  var dataHasWebPak: Bool { status["data_webpak"] == "1" }
  var dataHasBinPk3: Bool { status["data_binpk3"] == "1" }

  private var folderLines: [String: String] { looked ?? status }
  var folder: String? { folderLines["folder"].flatMap { $0.isEmpty ? nil : $0 } }
  var folderState: String { folderLines["folder_state"] ?? "none" }
  var folderMessage: String { folderLines["folder_message"] ?? "" }
  var folderHasWebPak: Bool { folderLines["folder_webpak"] == "1" }
  var folderHasBinPk3: Bool { folderLines["folder_binpk3"] == "1" }

  var readyOn: Source? { status["ready"] == "1" ? Source(rawValue: status["source"] ?? "") : nil }
  var inUse: Source? { openedOn != nil && openedOn == readyOn ? openedOn : nil }
  var fetching: Bool { using || !(status["busy"] ?? "").isEmpty }

  var importProgress: ByteProgress? {
    guard let done = Int64(status["import_bytes"] ?? ""),
          let total = Int64(status["import_total"] ?? ""), total > 0 else { return nil }
    return ByteProgress(done: min(done, total), total: total)
  }

  var playsAtOnce: Bool { readyOn == choice && !(choice == .folder && looked != nil) }

  func canPlay(_ source: Source) -> Bool {
    switch source {
    case .depot: return depotFound
    case .steam: return bottleFound
    case .folder: return folderState == "ok"
    }
  }

  var canPlaySelected: Bool { canPlay(choice) }

  private func nonEmpty(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
  }

  var inUsePath: String? { nonEmpty(status["in_use_path"]) }
  var inUseLabel: String? { nonEmpty(status["in_use_label"]) }
  var depotDir: String? { nonEmpty(status["depot_dir"]) }
  var hasPendingPrefsSave: Bool { prefsSaveTask != nil || !pendingPrefUpdates.isEmpty }

  var depotDisplayPath: String? {
    if readyOn == .depot {
      return inUsePath ?? depotSnapshot.depotURL?.path ?? depotDir ?? depotURL.path
    }
    if depotFound || depotState == "downloading" {
      return depotSnapshot.depotURL?.path ?? depotDir ?? depotURL.path
    }
    return nil
  }

  var bottleDisplayPath: String? {
    if readyOn == .steam {
      return inUsePath ?? nonEmpty(bottleDir)
    }
    return nonEmpty(bottleDir)
  }

  var folderDisplayPath: String? {
    if readyOn == .folder && looked == nil {
      return inUsePath ?? folder
    }
    return folder
  }

  var bottleSourceLabel: String {
    if readyOn == .steam, let label = inUseLabel { return label }
    if let label = nonEmpty(status["bottle_source"]) { return label }
    if let range = bottleDir.range(of: "/CrossOver/Bottles/") {
      let rest = bottleDir[range.upperBound...]
      let name = rest.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
      return name.isEmpty ? "CrossOver" : "CrossOver (\(name))"
    }
    if bottleDir.contains("CrossOver") { return "CrossOver" }
    if bottleDir.contains("/QL on Mac/bottle") || bottleDir.contains("QL on Mac") { return "Previous QL on Mac install" }
    if bottleDir.contains("/Quakes on Mac/bottle") || bottleDir.contains("Quakes on Mac") { return "Quakes on Mac bottle" }
    return "Existing install"
  }

  var homeConfigPresent: Bool { status["home_config_present"] == "yes" }
  var homeConfigDir: String? { nonEmpty(status["home_config_dir"]) }
  var detectedConfigDir: String? { nonEmpty(status["detected_config_dir"]) }
  var detectedConfigLabel: String? { nonEmpty(status["detected_config_label"]) }
  var detectedConfigCount: Int { Int(status["detected_config_count"] ?? "") ?? 0 }
  var importedConfigFrom: String? { nonEmpty(status["imported_config_from"]) }
  var gameDataDir: String? { nonEmpty(status["data"]) }
  var hasScript: Bool { script != nil || preview }
  var isDepotGuide: Bool { phase == .depotGuide }

  func start() {
    guard !preview else { return }
    refreshSteamApp()
    observeWorkspace()
    refresh()
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
      Task { @MainActor in
        self?.refreshSteamApp()
        self?.refresh()
      }
    }
  }

  func stop() {
    timer?.invalidate()
    timer = nil
    copyResetTask?.cancel()
    copyResetTask = nil
    watcher?.stop()
    watcher = nil
    let nc = NSWorkspace.shared.notificationCenter
    for obs in workspaceObservers { nc.removeObserver(obs) }
    workspaceObservers.removeAll()
  }

  private func observeWorkspace() {
    guard workspaceObservers.isEmpty else { return }
    let nc = NSWorkspace.shared.notificationCenter
    let names: [Notification.Name] = [
      NSWorkspace.didLaunchApplicationNotification,
      NSWorkspace.didTerminateApplicationNotification,
    ]
    for name in names {
      let obs = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor in
          self?.refreshSteamApp()
        }
      }
      workspaceObservers.append(obs)
    }
  }

  func refreshSteamApp() {
    guard !preview else { return }
    let now = probeSteamApp()
    if now != steamApp {
      steamApp = now
      if now != .absent && problem == Self.steamNotInstalledProblem {
        problem = nil
      }
    }
    if now == .running && openingSteam {
      openingSteam = false
    }
  }

  func refresh() {
    guard !preview, !refreshing, let script else { return }
    refreshing = true
    asked += 1
    let number = asked
    let generation = prefsGeneration
    let env = ProcessInfo.processInfo.environment
    Task {
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      refreshing = false
      guard !values.isEmpty else { return }
      applyStatus(values, generation: generation)
      if let from = verdictFrom, number >= from {
        verdictFrom = nil
        if let target = playing, readyOn == target {
          openedOn = target
          playing = nil
          launchOrPromptSteam()
        } else {
          playing = nil
        }
      }
    }
  }

  private func applyStatus(_ values: [String: String], generation: Int) {
    guard !values.isEmpty else { return }
    let first = !loaded
    status = values
    loaded = true
    if generation == prefsGeneration && !hasPendingPrefsSave {
      if let rawHUD = values["pref_metal_hud"] {
        metalHUD = rawHUD == "1"
      }
      if let rawFPS = values["pref_fps"], let parsed = QLNativeFrameCap(rawValue: rawFPS) {
        frameCap = parsed
      }
      if let rawSkip = values["pref_skip_launcher"] {
        skipLauncher = rawSkip == "1"
      }
      if let rawDebug = values["pref_debug_logging"] {
        debugLogging = rawDebug == "1"
      }
    }
    if let seen = looked?["folder"], values["folder"] == seen, values["source"] == Source.folder.rawValue {
      looked = nil
    }
    if first {
      openedOn = readyOn
      if let chosen = Source(rawValue: values["source"] ?? "") {
        choice = chosen
      } else if values["depot"] == "found" || values["depot_copied"] == "1" {
        choice = .depot
      } else if values["steam"] == "found" {
        choice = .steam
      } else {
        choice = .depot
      }
    }
  }

  func setMetalHUD(_ enabled: Bool) {
    guard loaded, metalHUD != enabled else { return }
    metalHUD = enabled
    queuePrefUpdate(key: "metal_hud", value: enabled ? "1" : "0")
  }

  func setFrameCap(_ cap: QLNativeFrameCap) {
    guard loaded, frameCap != cap else { return }
    frameCap = cap
    queuePrefUpdate(key: "fps", value: cap.rawValue)
  }

  func setSkipLauncher(_ enabled: Bool) {
    guard loaded, skipLauncher != enabled else { return }
    skipLauncher = enabled
    queuePrefUpdate(key: "skip_launcher", value: enabled ? "1" : "0")
  }

  func setDebugLogging(_ enabled: Bool) {
    guard loaded, debugLogging != enabled else { return }
    debugLogging = enabled
    queuePrefUpdate(key: "debug_logging", value: enabled ? "1" : "0")
  }

  static func currentScreenLimit() -> String? {
    guard let screen = NSScreen.main ?? NSScreen.screens.first else { return nil }
    let locale = Locale(identifier: "en_US_POSIX")
    let intervals = String(
      format: "%.1f %.1f",
      locale: locale,
      screen.minimumRefreshInterval * 1000,
      screen.maximumRefreshInterval * 1000
    )
    return "\(screen.maximumFramesPerSecond) \(intervals)"
  }

  static func showCollectLogsAlert(zip: String?, problem: String?) {
    let alert = NSAlert()
    if let zip {
      let folder = FileManager.default.displayName(atPath: (zip as NSString).deletingLastPathComponent)
      alert.messageText = "Logs collected"
      alert.informativeText = "Saved \((zip as NSString).lastPathComponent) to \(folder). Attach it to a GitHub issue for troubleshooting.\n\nPersonal paths, names, IP addresses, Steam IDs, and passwords are redacted."
      alert.addButton(withTitle: "Close").keyEquivalent = "\r"
      alert.addButton(withTitle: "Show in Finder")
    } else {
      alert.alertStyle = .warning
      alert.messageText = "Couldn't collect logs"
      let detail = (problem?.isEmpty == false) ? problem! : "Log collection failed."
      alert.informativeText = "\(detail)\n\nLogs are in ~/Library/Logs/Quakes on Mac."
      alert.addButton(withTitle: "Close").keyEquivalent = "\r"
    }
    NSApp?.activate(ignoringOtherApps: true)
    let window = alert.window
    let closeButton = alert.buttons.first
    let escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      guard event.keyCode == 53 else { return event }
      let eventWindowNumber = event.windowNumber
      let handled = MainActor.assumeIsolated {
        guard eventWindowNumber > 0, window.windowNumber == eventWindowNumber else { return false }
        closeButton?.performClick(nil)
        return true
      }
      return handled ? nil : event
    }
    let response = alert.runModal()
    if let escapeMonitor {
      NSEvent.removeMonitor(escapeMonitor)
    }
    if let zip, response == .alertSecondButtonReturn {
      NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: zip)])
    }
  }

  func collectLogs(completion: (@MainActor (String?, String?) -> Void)? = nil) {
    guard !preview, !collectingLogs else {
      completion?(nil, nil)
      return
    }
    guard let script else {
      let err = "Log collection is unavailable because first-start.conf is missing."
      presentCollectLogsResult(nil, err)
      completion?(nil, err)
      return
    }
    collectingLogs = true
    var env = ProcessInfo.processInfo.environment
    if let limit = screenLimitProvider(), !limit.isEmpty {
      env["QLN_SCREEN_LIMIT"] = limit
    }
    Task { [weak self] in
      let result = await Backend.run(script: script, arguments: ["collect-logs"], environment: env)
      guard let self else { return }
      self.collectingLogs = false
      let path = result.output.split(separator: "\n")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .last { !$0.isEmpty } ?? ""
      let zip: String?
      let problem: String?
      if result.code == 0, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
        zip = path
        problem = nil
      } else {
        zip = nil
        problem = Backend.reason(in: result.output) ?? "Log collection failed."
      }
      self.presentCollectLogsResult(zip, problem)
      completion?(zip, problem)
    }
  }

  private func queuePrefUpdate(key: String, value: String) {
    prefsGeneration += 1
    prefsProblem = nil
    guard !preview, let script else { return }
    pendingPrefUpdates[key] = value
    guard prefsSaveTask == nil else { return }
    prefsSaveTask = Task { [weak self] in
      guard let self else { return }
      while !self.pendingPrefUpdates.isEmpty {
        let batch = self.pendingPrefUpdates
        self.pendingPrefUpdates.removeAll()
        let pairs = batch.keys.sorted().compactMap { key in
          batch[key].map { "\(key)=\($0)" }
        }
        let env = ProcessInfo.processInfo.environment
        let result = await Backend.run(
          script: script,
          arguments: ["prefs", "set"] + pairs,
          environment: env
        )
        if result.code != 0 {
          self.prefsProblem = Backend.reason(in: result.output) ?? "Launch options could not be saved."
        }
      }
      self.prefsSaveTask = nil
    }
  }

  func openConfigFolder() {
    guard !preview else { return }
    guard let dir = homeConfigDir else {
      configProblem = "Config folder is not available yet."
      return
    }
    configProblem = nil
    if !revealConfigFolder(URL(fileURLWithPath: dir)) {
      configProblem = "Config folder could not be opened."
    }
  }

  func importDetectedConfig(completion: @escaping (Bool) -> Void = { _ in }) {
    guard let sourceDir = detectedConfigDir else {
      completion(false)
      return
    }
    updateConfig(importing: sourceDir, completion: completion)
  }

  func chooseConfigFolder() {
    guard !preview, configAction == nil, !fetching, playing == nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a Quake Live config folder."
    panel.prompt = "Import"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    updateConfig(importing: url.path)
  }

  func applyStarterConfig(completion: @escaping (Bool) -> Void) {
    updateConfig(importing: nil, completion: completion)
  }

  private func updateConfig(importing sourceDir: String?, completion: @escaping (Bool) -> Void = { _ in }) {
    guard !preview, configAction == nil, !fetching, playing == nil, let script else {
      completion(false)
      return
    }
    configProblem = nil
    configAction = sourceDir == nil ? .applyingStarter : .importing
    let arguments = sourceDir.map { ["import-config", $0] } ?? ["apply-defaults"]
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: arguments, environment: env)
      let ok = (result.code == 0)
      if !ok {
        let fallback = sourceDir == nil ? "Starter Config could not be applied." : "Config could not be imported."
        configProblem = Backend.reason(in: result.output) ?? fallback
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      configAction = nil
      completion(ok)
    }
  }

  func openGameDataFolder() {
    guard !preview else { return }
    guard let dir = gameDataDir else {
      problem = "Game data folder is not available yet."
      return
    }
    problem = nil
    if !revealFolder(URL(fileURLWithPath: dir)) {
      problem = "Game data folder could not be opened."
    }
  }

  func selectSourceOnly(_ source: Source) {
    guard playing == nil, !fetching else { return }
    choice = source
    problem = nil
  }

  func cancelSourceChange() {
    guard playing == nil, !fetching else { return }
    looked = nil
    problem = nil
    if let active = readyOn {
      choice = active
    }
  }

  func select(_ source: Source) {
    guard playing == nil, !fetching else { return }
    choice = source
    problem = nil
    if source == .folder && folder == nil {
      chooseFolder()
    }
  }

  func chooseFolder() {
    guard playing == nil, !fetching else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a Quake Live folder or pak00.pk3."
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    look(at: url.path)
  }

  func look(at path: String, then: @escaping () -> Void = {}) {
    guard !preview, let script else { return }
    choice = .folder
    problem = nil
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: ["check", "folder", path], environment: env)
      let lines = Backend.values(result.output)
      if result.code == 0, lines["folder_state"] != nil {
        looked = lines
      } else {
        looked = nil
        problem = Backend.reason(in: result.output) ?? "That folder could not be checked."
      }
      then()
    }
  }

  func startSteamDepotGuide() {
    guard !fetching, playing == nil else { return }
    problem = nil
    choice = .depot
    autoCloned = false
    autoCloneTriggered = false
    phase = .depotGuide
    copyDepotCommand()
    if !preview {
      refreshSteamApp()
      if steamApp == .absent {
        problem = Self.steamNotInstalledProblem
      } else if !openURL(QLNativeArt.steamConsoleURL) {
        problem = "Steam could not be opened. Install Steam from store.steampowered.com first."
      }
      startDepotWatcher()
    }
  }

  func openGetSteam() {
    guard !preview else { return }
    problem = nil
    if !openURL(QLNativeArt.getSteamURL) {
      problem = "Could not open store.steampowered.com."
    }
  }

  func copyDepotCommand() {
    if !preview {
      copyToClipboard(QLNativeArt.depotCommand)
    }
    copiedFeedback = true
    copyResetTask?.cancel()
    copyResetTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 2_400_000_000)
      guard !Task.isCancelled else { return }
      self?.copiedFeedback = false
    }
  }

  func reopenSteamConsole() {
    guard !preview else { return }
    problem = nil
    if !openURL(QLNativeArt.steamConsoleURL) {
      problem = "Steam could not be opened. Install Steam from store.steampowered.com first."
    }
  }

  func showSteamApp() {
    guard !preview else { return }
    problem = nil
    if !openSteamApp() {
      problem = "Steam was not found in Applications. Install Steam first."
    }
  }

  func triggerOpenSteam() {
    guard !preview else { return }
    problem = nil
    openingSteam = true
    if !openSteamApp() {
      openingSteam = false
      problem = "Steam was not found in Applications. Install Steam or continue offline."
    }
  }

  func cancelDepotGuide() {
    watcher?.stop()
    watcher = nil
    autoCloneTriggered = false
    phase = .choices
    problem = nil
    if !preview {
      activateWindow()
    }
  }

  func importDepotAvailable() {
    guard depotSnapshot.pakReady, !using else { return }
    autoCloneTriggered = true
    watcher?.stop()
    watcher = nil
    var extra: [String] = []
    if !depotSnapshot.webPakReady { extra.append("--no-webpak") }
    if !depotSnapshot.binPk3Ready { extra.append("--no-binpk3") }
    runImport(.depot, extraArgs: extra, depotOverride: depotSnapshot.depotURL) { [weak self] ok in
      guard let self else { return }
      if ok {
        self.openedOn = .depot
        self.autoCloned = true
        self.phase = .choices
        self.activateWindow()
      } else {
        self.autoCloneTriggered = false
      }
    }
  }

  private func startDepotWatcher() {
    watcher?.stop()
    let w = QLNativeDepotWatcher(depotURLs: depotCandidateURLs, expectedPakSize: expectedPakSize) { [weak self] snapshot in
      guard let self, self.watcher != nil else { return }
      self.depotSnapshot = snapshot
      if snapshot.allReady && !self.autoCloneTriggered && !self.using {
        self.autoCloneTriggered = true
        self.watcher?.stop()
        self.watcher = nil
        self.runImport(.depot, depotOverride: snapshot.depotURL) { [weak self] ok in
          guard let self else { return }
          if ok {
            self.openedOn = .depot
            self.autoCloned = true
            self.phase = .choices
            self.activateWindow()
          } else {
            self.autoCloneTriggered = false
          }
        }
      }
    }
    watcher = w
    w.start()
  }

  func play() {
    guard playing == nil, !fetching, configAction == nil, canPlaySelected else { return }
    problem = nil
    if playsAtOnce {
      launchOrPromptSteam()
      return
    }
    playing = choice
    runImport(choice, folder: choice == .folder ? folder : nil) { [weak self] _ in
      guard let self else { return }
      self.verdictFrom = self.asked + 1
    }
  }

  func continueOffline() {
    bypassSteamCheck = true
    phase = .choices
    becomeTheGame()
  }

  func dismissSteamPrompt() {
    openingSteam = false
    phase = .choices
  }

  private func launchOrPromptSteam() {
    refreshSteamApp()
    if steamApp == .running || bypassSteamCheck {
      becomeTheGame()
    } else {
      phase = .steamPrompt
    }
  }

  private func runImport(
    _ source: Source,
    folder: String? = nil,
    extraArgs: [String] = [],
    depotOverride: URL? = nil,
    completion: @escaping (Bool) -> Void = { _ in }
  ) {
    guard !preview, !using, let script else { return }
    problem = nil
    using = true
    var args = ["use", source.rawValue]
    if let folder, source == .folder { args.append(folder) }
    args.append(contentsOf: extraArgs)
    var env = ProcessInfo.processInfo.environment
    env.removeValue(forKey: "QLN_IMPORT_CONFIG")
    if source == .depot, let depotOverride {
      env["QLN_STEAM_DEPOT"] = depotOverride.path
    }
    Task {
      let result = await Backend.run(script: script, arguments: args, environment: env)
      using = false
      let ok = (result.code == 0)
      if !ok {
        if source != .folder {
          problem = Backend.reason(in: result.output) ?? "The game's files could not be imported."
        }
      }
      completion(ok)
      refresh()
    }
  }

  static func rotateLogFile(atPath base: String) {
    let fm = FileManager.default
    guard let attrs = try? fm.attributesOfItem(atPath: base),
          let size = attrs[.size] as? NSNumber,
          size.int64Value > 0 else {
      return
    }
    let oldest = "\(base).4"
    if fm.fileExists(atPath: oldest) {
      try? fm.removeItem(atPath: oldest)
    }
    for i in stride(from: 3, through: 1, by: -1) {
      let src = "\(base).\(i)"
      let dst = "\(base).\(i + 1)"
      if fm.fileExists(atPath: src) {
        if fm.fileExists(atPath: dst) {
          try? fm.removeItem(atPath: dst)
        }
        try? fm.moveItem(atPath: src, toPath: dst)
      }
    }
    let first = "\(base).1"
    if fm.fileExists(atPath: first) {
      try? fm.removeItem(atPath: first)
    }
    try? fm.moveItem(atPath: base, toPath: first)
  }

  static func applyLaunchEnvironment(
    metalHUD: Bool,
    frameCap: QLNativeFrameCap,
    debugLogging: Bool = false,
    environment: [String: String]? = nil
  ) {
    if metalHUD {
      setenv("MTL_HUD_ENABLED", "1", 1)
    } else {
      unsetenv("MTL_HUD_ENABLED")
    }
    if let args = frameCap.launchArgs {
      setenv("QLN_LAUNCH_ARGS", args, 1)
    } else {
      unsetenv("QLN_LAUNCH_ARGS")
    }
    if debugLogging {
      let env = environment ?? ProcessInfo.processInfo.environment
      let logsDir: String
      if let qom = env["QOM_LOGS"], !qom.isEmpty {
        logsDir = qom
      } else if let ql = env["QL_LOGS"], !ql.isEmpty {
        logsDir = ql
      } else {
        logsDir = URL(fileURLWithPath: Self.homeDirectoryPath)
          .appendingPathComponent("Library/Logs/Quakes on Mac").path
      }
      try? FileManager.default.createDirectory(atPath: logsDir, withIntermediateDirectories: true)
      rotateLogFile(atPath: (logsDir as NSString).appendingPathComponent("ql-native.log"))
      rotateLogFile(atPath: (logsDir as NSString).appendingPathComponent("flip-trace.log"))
      let flipTrace = (logsDir as NSString).appendingPathComponent("flip-trace.log")
      setenv("QLM_DEBUG", "1", 1)
      setenv("QLM_STATS", "1000", 1)
      setenv("QLM_FLIP_TRACE", flipTrace, 1)
    } else {
      unsetenv("QLM_DEBUG")
      unsetenv("QLM_STATS")
      unsetenv("QLM_FLIP_TRACE")
    }
  }

  private func becomeTheGame() {
    guard !preview else { return }
    if applauncher_is_window() == 0 {
      playing = nil
      problem = "This window was opened by itself, not by \(QLNativeArt.name): there is no game to start from here."
      return
    }
    if hasPendingPrefsSave {
      playing = choice
      Task { [weak self] in
        guard let self else { return }
        while let pending = self.prefsSaveTask {
          await pending.value
        }
        self.execHandover()
      }
      return
    }
    execHandover()
  }

  private func execHandover() {
    guard !preview else { return }
    stop()
    Self.applyLaunchEnvironment(metalHUD: metalHUD, frameCap: frameCap, debugLogging: debugLogging)
    _ = applauncher_play(CommandLine.unsafeArgv)
    playing = nil
    problem = "\(QLNativeArt.name) could not be started: \(String(cString: strerror(errno)))."
    start()
  }
}
