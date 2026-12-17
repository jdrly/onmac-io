import AppKit
import Foundation
import SwiftUI

enum Q1NativeArt {
  static let gameID = "quake-metal"
  static let name = "Quake Native"
  static let gameName = "Quake"
  static let depotCommand = "download_depot 2310 2311"
  static let steamConsoleURL = URL(string: "steam://open/console")!
  static let getSteamURL = URL(string: "https://store.steampowered.com/about/")!
  static let steamBundleID = "com.valvesoftware.steam"
  static let unofficial = "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake is a trademark of id Software LLC."
}

struct Q1NativeByteProgress: Equatable, Sendable {
  let done: Int64
  let total: Int64
}

enum Q1NativeFrameCap: String, CaseIterable, Hashable, Sendable {
  case fps154 = "154"
  case fps231 = "231"
  case fps308 = "308"
  case uncapped = "0"

  var label: String {
    self == .uncapped ? "Uncapped" : rawValue
  }
}

struct Q1NativeDepotSnapshot: Equatable, Sendable {
  var depotExists = false
  var expectedPaks = 2
  var validPaks = 0
  var presentPaks = 0
  var requiredReady = false
  var hasInvalidPaks = false
  var totalBytes: Int64 = 0
  var hasTempFiles = false
  var modified: [TimeInterval] = []
  var stable = false
  var depotURL: URL? = nil
  var pak0Present: Bool? = nil
  var pak0Valid: Bool? = nil
  var pak1Present: Bool? = nil
  var pak1Valid: Bool? = nil

  var filesReady: Bool {
    expectedPaks > 0 && requiredReady && !hasInvalidPaks && !hasTempFiles
  }

  var allReady: Bool {
    filesReady && stable
  }

  var fraction: Double {
    guard expectedPaks > 0 else { return 0 }
    if allReady { return 1 }
    if validPaks == 0 && presentPaks == 0 && !hasTempFiles { return 0 }
    let target = max(expectedPaks, presentPaks)
    return min(max(Double(validPaks) / Double(target), 0.08), 0.96)
  }
}

final class Q1NativeDepotWatcher: @unchecked Sendable {
  private struct CandidateState {
    var lastStamp: [(Int64, TimeInterval)]?
    var firstStableAt: Date?
  }

  private let depotURLs: [URL]
  private let stabilitySeconds: TimeInterval
  private let onUpdate: @MainActor @Sendable (Q1NativeDepotSnapshot) -> Void

  private var pollTimer: Timer?
  private var fsSources: [DispatchSourceFileSystemObject] = []
  private var watchedPaths: Set<String> = []
  private var candidateStates: [String: CandidateState] = [:]

  init(
    depotURLs: [URL],
    stabilitySeconds: TimeInterval = 1.0,
    onUpdate: @escaping @MainActor @Sendable (Q1NativeDepotSnapshot) -> Void
  ) {
    self.depotURLs = depotURLs
    self.stabilitySeconds = stabilitySeconds
    self.onUpdate = onUpdate
  }

  func start() {
    stop()
    armFileSystemWatches()
    poll()
    pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      self?.poll()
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

  deinit {
    stop()
  }

  private func armFileSystemWatches() {
    let fm = FileManager.default
    for depotURL in depotURLs {
      var candidates: [URL] = [
        depotURL,
        depotURL.deletingLastPathComponent(),
        depotURL.deletingLastPathComponent().deletingLastPathComponent(),
      ]
      if let id1Dir = Self.locateSubdir(named: "id1", in: depotURL) {
        candidates.append(id1Dir)
      }
      if let rereleaseDir = Self.locateSubdir(named: "rerelease", in: depotURL) {
        candidates.append(rereleaseDir)
        if let rrId1 = Self.locateSubdir(named: "id1", in: rereleaseDir) {
          candidates.append(rrId1)
        }
      }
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
    var best = Q1NativeDepotSnapshot()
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

  private func isBetter(_ candidate: Q1NativeDepotSnapshot, than current: Q1NativeDepotSnapshot) -> Bool {
    if candidate.allReady != current.allReady { return candidate.allReady }
    if candidate.filesReady != current.filesReady { return candidate.filesReady }
    if candidate.validPaks != current.validPaks { return candidate.validPaks > current.validPaks }
    if candidate.totalBytes != current.totalBytes { return candidate.totalBytes > current.totalBytes }
    if candidate.depotExists != current.depotExists { return candidate.depotExists }
    return false
  }

  private func pollCandidate(_ depotURL: URL, now: Date) -> Q1NativeDepotSnapshot {
    let fm = FileManager.default
    let key = depotURL.path
    var state = candidateStates[key] ?? CandidateState()
    var snap = Q1NativeDepotSnapshot()
    var isDir: ObjCBool = false
    snap.depotExists = fm.fileExists(atPath: depotURL.path, isDirectory: &isDir) && isDir.boolValue

    guard snap.depotExists else {
      candidateStates.removeValue(forKey: key)
      return snap
    }

    snap.depotURL = depotURL
    let id1Dir = Self.locateSubdir(named: "id1", in: depotURL)
    let rereleaseDir = Self.locateSubdir(named: "rerelease", in: depotURL)
    let rereleaseId1Dir = rereleaseDir.flatMap { Self.locateSubdir(named: "id1", in: $0) }
    var searchDirs: [URL] = []
    if let id1Dir { searchDirs.append(id1Dir) }
    if let rereleaseId1Dir { searchDirs.append(rereleaseId1Dir) }
    searchDirs.append(depotURL)

    var tempCheckDirs = searchDirs
    if let rereleaseDir { tempCheckDirs.append(rereleaseDir) }
    snap.hasTempFiles = tempCheckDirs.contains { Self.containsTempFiles(in: $0) }

    var stamps: [(Int64, TimeInterval)] = []
    var validCount = 0
    var presentCount = 0
    var invalidCount = 0
    var totalBytes: Int64 = 0

    let targets: [(name: String, requireEntry: String?)] = [
      ("pak0.pak", nil),
      ("pak1.pak", "maps/e2m1.bsp"),
    ]
    for (index, target) in targets.enumerated() {
      let present: Bool
      let valid: Bool
      if let pakURL = Self.locateFile(named: target.name, in: searchDirs),
         let info = Self.statInfo(pakURL) {
        present = true
        presentCount += 1
        totalBytes += info.size
        stamps.append((info.size, info.mtime))
        if Self.isValidQuakePack(pakURL, fileSize: info.size, requireEntry: target.requireEntry) {
          valid = true
          validCount += 1
        } else {
          valid = false
          invalidCount += 1
        }
      } else {
        present = false
        valid = false
        stamps.append((-1, -1))
      }
      if index == 0 {
        snap.pak0Present = present
        snap.pak0Valid = snap.hasTempFiles ? false : valid
      } else {
        snap.pak1Present = present
        snap.pak1Valid = snap.hasTempFiles ? false : valid
      }
    }

    snap.modified = stamps.map { $0.1 }
    snap.presentPaks = presentCount
    snap.totalBytes = totalBytes
    snap.validPaks = snap.hasTempFiles ? 0 : validCount
    snap.hasInvalidPaks = invalidCount > 0
    snap.requiredReady = validCount == snap.expectedPaks

    let allValid = snap.filesReady
    if allValid, let prev = state.lastStamp, stampsEqual(prev, stamps) {
      if state.firstStableAt == nil { state.firstStableAt = now }
    } else {
      state.firstStableAt = allValid ? now : nil
    }
    state.lastStamp = stamps
    snap.stable = state.firstStableAt.map { now.timeIntervalSince($0) >= stabilitySeconds } ?? false
    candidateStates[key] = state
    return snap
  }

  private func stampsEqual(_ a: [(Int64, TimeInterval)], _ b: [(Int64, TimeInterval)]) -> Bool {
    guard a.count == b.count else { return false }
    for i in 0..<a.count {
      if a[i].0 != b[i].0 || a[i].1 != b[i].1 { return false }
    }
    return true
  }

  static func locateSubdir(named target: String, in root: URL) -> URL? {
    let fm = FileManager.default
    let direct = root.appendingPathComponent(target)
    var isDir: ObjCBool = false
    if fm.fileExists(atPath: direct.path, isDirectory: &isDir), isDir.boolValue {
      return direct
    }
    let lower = target.lowercased()
    if let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) {
      for entry in entries where entry.lastPathComponent.lowercased() == lower {
        if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
          return entry
        }
      }
    }
    return nil
  }

  static func locateFile(named target: String, in dirs: [URL]) -> URL? {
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

  static func containsTempFiles(in dir: URL) -> Bool {
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return false }
    return entries.contains { name in
      let low = name.lowercased()
      return low.hasSuffix(".part") || low.hasSuffix(".tmp") || low.hasSuffix(".download") || low.hasSuffix(".downloading")
    }
  }

  private static func statInfo(_ url: URL) -> (size: Int64, mtime: TimeInterval)? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? NSNumber,
          let date = attrs[.modificationDate] as? Date else { return nil }
    return (size.int64Value, date.timeIntervalSinceReferenceDate)
  }

  static func isValidQuakePack(_ url: URL, fileSize: Int64? = nil, requireEntry: String? = nil) -> Bool {
    let resolvedSize: Int64
    if let fileSize {
      resolvedSize = fileSize
    } else if let info = statInfo(url) {
      resolvedSize = info.size
    } else {
      return false
    }
    guard resolvedSize >= 12, let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    guard let head = try? handle.read(upToCount: 12), head.count == 12 else { return false }
    let b = [UInt8](head)
    guard b[0] == 0x50 && b[1] == 0x41 && b[2] == 0x43 && b[3] == 0x4B else { return false }
    let dirOffset = UInt64(b[4]) | (UInt64(b[5]) << 8) | (UInt64(b[6]) << 16) | (UInt64(b[7]) << 24)
    let dirSize = UInt64(b[8]) | (UInt64(b[9]) << 8) | (UInt64(b[10]) << 16) | (UInt64(b[11]) << 24)
    guard dirOffset >= 12, dirSize > 0, dirSize % 64 == 0, dirOffset + dirSize <= UInt64(resolvedSize) else {
      return false
    }
    guard let required = requireEntry?.lowercased() else { return true }
    guard dirSize < 1_048_576 else { return false }
    do {
      try handle.seek(toOffset: dirOffset)
      guard let dirData = try handle.read(upToCount: Int(dirSize)), dirData.count == Int(dirSize) else { return false }
      let bytes = [UInt8](dirData)
      let count = bytes.count / 64
      for idx in 0..<count {
        let base = idx * 64
        var len = 0
        while len < 56 && bytes[base + len] != 0 {
          len += 1
        }
        if len > 0 {
          let name = String(decoding: bytes[base..<(base + len)], as: UTF8.self)
          if name.lowercased() == required {
            return true
          }
        }
      }
    } catch {
      return false
    }
    return false
  }
}

@MainActor
final class Q1NativeOnboardingModel: ObservableObject {
  enum Source: String, Sendable {
    case depot, steam, folder, free
  }

  enum SteamAppState: String, Equatable, Sendable {
    case running, stopped, absent
  }

  enum Phase: Equatable, Sendable {
    case choices
    case depotGuide
  }

  @Published var status: [String: String]
  @Published var loaded: Bool
  @Published var choice: Source
  @Published var phase: Phase
  @Published var steamApp: SteamAppState
  @Published var depotSnapshot: Q1NativeDepotSnapshot
  @Published var copiedFeedback = false
  @Published var openingSteam = false
  @Published var playing: Source?
  @Published var problem: String?
  @Published var metalHUD: Bool
  @Published var frameCap: Q1NativeFrameCap
  @Published var skipLauncher: Bool
  @Published var debugLogging: Bool
  @Published private(set) var collectingLogs = false
  @Published var prefsProblem: String?
  @Published var configProblem: String?
  @Published var configNotice: String?
  @Published private(set) var importingConfig = false
  @Published private(set) var applyingDefaults = false
  @Published private(set) var using = false
  @Published private(set) var autoCloned = false
  @Published private(set) var looked: [String: String]?

  var copyToClipboard: @MainActor (String) -> Void = { text in
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
  }
  var openURL: @MainActor (URL) -> Bool = { url in
    NSWorkspace.shared.open(url)
  }
  var revealFolder: @MainActor (URL) -> Bool = { url in
    if !FileManager.default.fileExists(atPath: url.path) {
      try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    NSWorkspace.shared.activateFileViewerSelecting([url])
    return true
  }
  var openSteamApp: @MainActor () -> Bool = {
    if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Q1NativeArt.steamBundleID) {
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
  var probeSteamApp: @MainActor () -> SteamAppState = {
    let running = NSWorkspace.shared.runningApplications.contains { app in
      app.bundleIdentifier == Q1NativeArt.steamBundleID ||
        app.executableURL?.lastPathComponent == "steam_osx"
    }
    if running { return .running }
    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: Q1NativeArt.steamBundleID) != nil ||
       FileManager.default.fileExists(atPath: "/Applications/Steam.app") ||
       FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/Application Support/Steam/Steam.AppBundle") {
      return .stopped
    }
    return .absent
  }
  var activateWindow: @MainActor () -> Void = {
    NSApp?.activate(ignoringOtherApps: true)
    if let window = NSApp?.windows.first(where: { $0.isVisible && $0.canBecomeKey }) {
      window.makeKeyAndOrderFront(nil)
    } else {
      NSApp?.windows.first(where: { $0.isVisible })?.orderFrontRegardless()
    }
  }
  var screenLimitProvider: @MainActor () -> String? = {
    Q1NativeOnboardingModel.currentScreenLimit()
  }
  var presentCollectLogsResult: @MainActor (String?, String?) -> Void = { zip, problem in
    Q1NativeOnboardingModel.showCollectLogsAlert(zip: zip, problem: problem)
  }

  private static let steamNotInstalledProblem = "Steam is not installed on this Mac. Install Steam first, then open Steam's console."

  private let script: URL?
  private let preview: Bool
  private var timer: Timer?
  private var copyResetTask: Task<Void, Never>?
  private var workspaceObservers: [NSObjectProtocol] = []
  private var watcher: Q1NativeDepotWatcher?
  private var refreshing = false
  private var asked = 0
  private var verdictFrom: Int?
  private var openedOn: Source?
  private var autoCloneTriggered = false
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
    depotSnapshot = Q1NativeDepotSnapshot()
    metalHUD = false
    frameCap = .fps308
    skipLauncher = false
    debugLogging = false
  }

  init(
    status: [String: String],
    choice: Source? = nil,
    phase: Phase = .choices,
    steamApp: SteamAppState = .running,
    depotSnapshot: Q1NativeDepotSnapshot = Q1NativeDepotSnapshot(),
    copiedFeedback: Bool = false,
    openingSteam: Bool = false,
    using: Bool = false,
    autoCloned: Bool = false,
    importingConfig: Bool = false,
    applyingDefaults: Bool = false,
    collectingLogs: Bool = false,
    problem: String? = nil,
    configProblem: String? = nil,
    configNotice: String? = nil,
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
    self.importingConfig = importingConfig
    self.applyingDefaults = applyingDefaults
    self.collectingLogs = collectingLogs
    self.problem = problem
    self.configProblem = configProblem
    self.configNotice = configNotice
    self.prefsProblem = prefsProblem
    self.openedOn = openedOn
    self.metalHUD = status["pref_metal_hud"] == "1"
    self.frameCap = Q1NativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .fps308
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
      .appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2310/depot_2311")
  }

  private static var defaultSteamLegacyDepotURL: URL {
    URL(fileURLWithPath: homeDirectoryPath)
      .appendingPathComponent("Library/Application Support/Steam/steamapps/content/app_2310/depot_2311")
  }

  var depotCandidateURLs: [URL] {
    if let env = ProcessInfo.processInfo.environment["Q1M_DEPOT_DIR"], !env.isEmpty {
      return [URL(fileURLWithPath: env)]
    }
    var raw: [URL] = []
    if let fromStatus = status["depot_dir"], !fromStatus.isEmpty {
      raw.append(URL(fileURLWithPath: fromStatus))
    }
    raw.append(Self.defaultSteamAppBundleDepotURL)
    raw.append(Self.defaultSteamLegacyDepotURL)
    return Self.deduplicateURLs(raw)
  }

  private static func deduplicateURLs(_ raw: [URL]) -> [URL] {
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

  var isDepotGuide: Bool { phase == .depotGuide }

  var depotState: String { status["depot_state"] ?? status["depot"] ?? "absent" }
  var depotPaks: Int { Int(status["depot_paks"] ?? "") ?? 0 }
  var depotFound: Bool { depotState == "found" || depotSnapshot.allReady }
  var steamInstallFound: Bool { status["steam"] == "found" }
  var steamInstallDir: String { status["steam_dir"] ?? "" }
  var freeState: String { status["free"] ?? "absent" }
  var freeReady: Bool { freeState == "ready" }
  var freeMessage: String { status["free_message"] ?? "" }

  private var folderLines: [String: String] { looked ?? status }
  var folder: String? { folderLines["folder"].flatMap { $0.isEmpty ? nil : $0 } }
  var folderState: String { folderLines["folder_state"] ?? "none" }
  var folderMessage: String { folderLines["folder_message"] ?? "" }

  var readyOn: Source? { status["ready"] == "1" ? Source(rawValue: status["source"] ?? "") : nil }
  var inUse: Source? { openedOn != nil && openedOn == readyOn ? openedOn : nil }
  var busyState: String { status["busy"] ?? "" }
  var fetching: Bool { using || !busyState.isEmpty }

  var isConfigBusy: Bool { importingConfig || applyingDefaults }
  var canApplyDefaults: Bool {
    loaded && !isConfigBusy && !fetching && playing == nil
  }

  var importProgress: Q1NativeByteProgress? {
    if let done = Int64(status["import_bytes"] ?? ""),
       let total = Int64(status["import_total"] ?? ""), total > 0 {
      return Q1NativeByteProgress(done: min(done, total), total: total)
    }
    if let done = Int64(status["free_bytes"] ?? ""),
       let total = Int64(status["free_total"] ?? ""), total > 0 {
      return Q1NativeByteProgress(done: min(done, total), total: total)
    }
    return nil
  }

  var playsAtOnce: Bool { readyOn == choice && !(choice == .folder && looked != nil) }

  var canPlaySelected: Bool {
    switch choice {
    case .depot: return depotFound
    case .steam: return steamInstallFound
    case .folder: return folderState == "ok"
    case .free: return true
    }
  }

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
    if depotFound || depotState == "downloading" || depotState == "invalid" {
      return depotSnapshot.depotURL?.path ?? depotDir ?? depotURL.path
    }
    return nil
  }

  var steamInstallDisplayPath: String? {
    if readyOn == .steam {
      return inUsePath ?? nonEmpty(steamInstallDir)
    }
    return nonEmpty(steamInstallDir)
  }

  var folderDisplayPath: String? {
    if readyOn == .folder && looked == nil {
      return inUsePath ?? folder
    }
    return folder
  }

  var steamInstallSourceLabel: String {
    if readyOn == .steam, let label = inUseLabel { return label }
    if let range = steamInstallDir.range(of: "/CrossOver/Bottles/") {
      let rest = steamInstallDir[range.upperBound...]
      let name = rest.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
      return name.isEmpty ? "CrossOver" : "CrossOver (\(name))"
    }
    if steamInstallDir.contains("CrossOver") { return "CrossOver" }
    return "Steam install"
  }

  var homeConfigPresent: Bool { status["home_config_present"] == "yes" }
  var homeConfigDir: String? { nonEmpty(status["home_config_dir"]) }
  var detectedConfigDir: String? { nonEmpty(status["detected_config_dir"]) }
  var detectedConfigLabel: String? { nonEmpty(status["detected_config_label"]) }
  var detectedConfigCount: Int { Int(status["detected_config_count"] ?? "") ?? 0 }
  var importedConfigFrom: String? { nonEmpty(status["imported_config_from"]) }
  var proDefaultsApplied: Bool { status["pro_defaults_applied"] == "1" || configNotice == "Applied" }
  var gameDataDir: String? { nonEmpty(status["data"]) }
  var hasScript: Bool { script != nil || preview }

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
          becomeTheGame()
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
      if let rawFPS = values["pref_fps"] {
        frameCap = Q1NativeFrameCap(rawValue: rawFPS) ?? .fps308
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
      } else if values["depot_state"] == "found" || values["depot"] == "found" {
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

  func setFrameCap(_ cap: Q1NativeFrameCap) {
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
      alert.informativeText = "Saved \((zip as NSString).lastPathComponent) to \(folder). Attach it to a GitHub issue for troubleshooting.\n\nPersonal paths, names, player chat, IP addresses, Steam IDs, and passwords are redacted."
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
      let err = "Log collection is unavailable in this build."
      presentCollectLogsResult(nil, err)
      completion?(nil, err)
      return
    }
    collectingLogs = true
    var env = ProcessInfo.processInfo.environment
    if let limit = screenLimitProvider(), !limit.isEmpty {
      env["Q1M_SCREEN_LIMIT"] = limit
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
    if !revealFolder(URL(fileURLWithPath: dir)) {
      configProblem = "Config folder could not be opened."
    }
  }

  func chooseConfigFolder() {
    guard !preview, !isConfigBusy, !fetching, playing == nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a folder containing ezQuake .cfg files."
    panel.prompt = "Import"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    importConfig(from: url.path)
  }

  func importDetectedConfig(completion: (@MainActor (Bool) -> Void)? = nil) {
    guard let sourceDir = detectedConfigDir else {
      completion?(false)
      return
    }
    importConfig(from: sourceDir, completion: completion)
  }

  func importConfig(from sourceDir: String, completion: (@MainActor (Bool) -> Void)? = nil) {
    guard !preview, !isConfigBusy, !fetching, playing == nil, let script else {
      completion?(false)
      return
    }
    configProblem = nil
    configNotice = nil
    importingConfig = true
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: ["import-config", sourceDir], environment: env)
      importingConfig = false
      let ok = (result.code == 0)
      if ok {
        configNotice = "Imported"
      } else {
        configProblem = Backend.reason(in: result.output) ?? "Config could not be imported."
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      completion?(ok)
    }
  }

  func applyProDefaults(completion: (@MainActor (Bool) -> Void)? = nil) {
    guard !preview, canApplyDefaults, let script else {
      completion?(false)
      return
    }
    configProblem = nil
    configNotice = nil
    applyingDefaults = true
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: ["pro-defaults"], environment: env)
      applyingDefaults = false
      let ok = (result.code == 0)
      if ok {
        configNotice = "Applied"
      } else {
        configProblem = Backend.reason(in: result.output) ?? "Pro defaults could not be applied."
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      completion?(ok)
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
    panel.message = "Choose a Quake folder or pak1.pak."
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    look(at: url.path)
  }

  func look(at path: String, then: (@MainActor () -> Void)? = nil) {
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
      then?()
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
      } else if !openURL(Q1NativeArt.steamConsoleURL) {
        problem = "Steam could not be opened. Install Steam from store.steampowered.com first."
      }
      startDepotWatcher()
    }
  }

  func openGetSteam() {
    guard !preview else { return }
    problem = nil
    if !openURL(Q1NativeArt.getSteamURL) {
      problem = "Could not open store.steampowered.com."
    }
  }

  func copyDepotCommand() {
    if !preview {
      copyToClipboard(Q1NativeArt.depotCommand)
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
    if !openURL(Q1NativeArt.steamConsoleURL) {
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
      problem = "Steam was not found in Applications. Install Steam first."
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

  func retryDepotImport() {
    guard phase == .depotGuide, !using else { return }
    problem = nil
    startDepotWatcher()
  }

  private func startDepotWatcher(afterFailure failed: Q1NativeDepotSnapshot? = nil) {
    watcher?.stop()
    watcher = nil

    let primary = Q1NativeDepotWatcher(depotURLs: depotCandidateURLs) { [weak self] snapshot in
      guard let self, self.watcher != nil else { return }
      self.depotSnapshot = snapshot
      if snapshot != failed && snapshot.allReady && !self.autoCloneTriggered && !self.using {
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
          } else if self.phase == .depotGuide {
            self.autoCloneTriggered = false
            self.startDepotWatcher(afterFailure: snapshot)
          }
        }
      }
    }
    watcher = primary
    primary.start()
  }

  func play() {
    guard playing == nil, !fetching, !isConfigBusy, canPlaySelected else { return }
    problem = nil
    if playsAtOnce {
      becomeTheGame()
      return
    }
    playing = choice
    runImport(choice, folder: choice == .folder ? folder : nil) { [weak self] _ in
      guard let self else { return }
      self.verdictFrom = self.asked + 1
    }
  }

  private func runImport(
    _ source: Source,
    folder: String? = nil,
    depotOverride: URL? = nil,
    completion: (@MainActor (Bool) -> Void)? = nil
  ) {
    guard !preview, !using, let script else { return }
    problem = nil
    using = true
    var args = ["use", source.rawValue]
    if let folder, source == .folder { args.append(folder) }
    var env = ProcessInfo.processInfo.environment
    if source == .depot, let depotOverride {
      env["Q1M_DEPOT_DIR"] = depotOverride.path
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
      completion?(ok)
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

  static func launchArguments(
    frameCap: Q1NativeFrameCap,
    debugLogging: Bool
  ) -> String {
    var parts = ["+cl_maxfps", frameCap.rawValue]
    if debugLogging {
      parts.append("-condebug")
    }
    return parts.joined(separator: " ")
  }

  static func applyLaunchEnvironment(
    metalHUD: Bool,
    frameCap: Q1NativeFrameCap,
    debugLogging: Bool = false,
    environment: [String: String]? = nil
  ) {
    if metalHUD {
      setenv("MTL_HUD_ENABLED", "1", 1)
    } else {
      unsetenv("MTL_HUD_ENABLED")
    }
    setenv("Q1M_FPS", frameCap.rawValue, 1)
    setenv("Q1M_FPS_IN_ARGS", "1", 1)
    let launchArgs = launchArguments(frameCap: frameCap, debugLogging: debugLogging)
    setenv("Q1M_LAUNCH_ARGS", launchArgs, 1)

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
    rotateLogFile(atPath: (logsDir as NSString).appendingPathComponent("q1-metal.log"))
    if debugLogging {
      let flipTrace = (logsDir as NSString).appendingPathComponent("flip-trace.log")
      rotateLogFile(atPath: flipTrace)
      setenv("Q1M_STATS", "1000", 1)
      setenv("Q1M_FLIP_TRACE", flipTrace, 1)
    } else {
      unsetenv("Q1M_STATS")
      unsetenv("Q1M_FLIP_TRACE")
      unsetenv("Q1M_DEBUG")
    }
  }

  private func becomeTheGame() {
    guard !preview else { return }
    if applauncher_is_window() == 0 {
      playing = nil
      problem = "This window was opened by itself, not by \(Q1NativeArt.name): there is no game to start from here."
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
    Self.applyLaunchEnvironment(
      metalHUD: metalHUD,
      frameCap: frameCap,
      debugLogging: debugLogging
    )
    _ = applauncher_play(CommandLine.unsafeArgv)
    playing = nil
    problem = "\(Q1NativeArt.name) could not be started: \(String(cString: strerror(errno)))."
    start()
  }
}
