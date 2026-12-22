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

struct Q1NativeLaunchPlan: Equatable, Sendable {
  let game: Q1NativeGame
  let metalHUD: Bool
  let frameCap: Q1NativeFrameCap
  let debugLogging: Bool

  func canStart(with status: [String: String]) -> Bool {
    game == .quakeWorld ? status["ready"] == "1" : Q1NativeSinglePlayer(status: status).installed.contains(game)
  }

  @MainActor
  func start(environment: [String: String] = ProcessInfo.processInfo.environment) {
    Q1NativeOnboardingModel.applyLaunchEnvironment(self, environment: environment)
    if game == .quakeWorld {
      _ = applauncher_play(CommandLine.unsafeArgv)
    } else {
      _ = applauncher_play_profile(CommandLine.unsafeArgv, "sp")
    }
  }
}

extension Q1NativeLaunchPlan {
  init(status: [String: String]) {
    self.init(
      game: Q1NativeGame(status["pref_game"] ?? "") ?? .quakeWorld,
      metalHUD: status["pref_metal_hud"] == "1",
      frameCap: Q1NativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .fps308,
      debugLogging: status["pref_debug_logging"] == "1"
    )
  }
}

struct Q1NativeDepotSnapshot: Equatable, Sendable {
  var depotExists = false
  var totalBytes: Int64 = 0
  var hasTempFiles = false
  var modified: [TimeInterval] = []
  var stable = false
  var depotURL: URL? = nil
  var packs: [LauncherPackState] = [.absent, .absent]

  var presentPaks: Int { packs.count { $0 != .absent } }
  var validPaks: Int { hasTempFiles ? 0 : packs.count { $0 == .verified } }
  var packRows: [LauncherFileCheckRow] {
    LauncherPackState.rows(packs, prefix: "", hasTempFiles: hasTempFiles, stable: stable)
  }

  var filesReady: Bool {
    validPaks == packs.count && !packs.isEmpty
  }

  var allReady: Bool {
    filesReady && stable
  }

  var fraction: Double {
    guard !packs.isEmpty else { return 0 }
    if allReady { return 1 }
    if validPaks == 0 && presentPaks == 0 && !hasTempFiles { return 0 }
    return min(max(Double(validPaks) / Double(packs.count), 0.08), 0.96)
  }
}

final class Q1NativeDepotWatcher: @unchecked Sendable {
  private let depotURLs: [URL]
  private let stabilitySeconds: TimeInterval
  private let onUpdate: @MainActor @Sendable (Q1NativeDepotSnapshot) -> Void

  private var pollTimer: Timer?
  private var fsSources: [DispatchSourceFileSystemObject] = []
  private var watchedPaths: Set<String> = []
  private var candidateStates: [String: LauncherPackStability] = [:]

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

    let targets: [(name: String, requireEntry: String?)] = [
      ("pak0.pak", nil),
      ("pak1.pak", "maps/e2m1.bsp"),
    ]
    for (index, target) in targets.enumerated() {
      if let pakURL = Self.locateFile(named: target.name, in: searchDirs),
         let info = Self.statInfo(pakURL) {
        snap.totalBytes += info.size
        stamps.append((info.size, info.mtime))
        snap.packs[index] = Self.checkPack(pakURL, fileSize: info.size, requireEntry: target.requireEntry)
      } else {
        stamps.append((-1, -1))
      }
    }

    snap.modified = stamps.map { $0.1 }

    snap.stable = candidateStates[key, default: LauncherPackStability()].update(
      stamps: stamps, packs: snap.packs, hasTempFiles: snap.hasTempFiles,
      now: now, interval: stabilitySeconds
    )
    return snap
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
    guard let size = fileSize ?? statInfo(url)?.size else { return false }
    return checkPack(url, fileSize: size, requireEntry: requireEntry) == .verified
  }

  private static func checkPack(_ url: URL, fileSize: Int64, requireEntry: String?) -> LauncherPackState {
    guard fileSize >= 12, let handle = try? FileHandle(forReadingFrom: url) else { return .incomplete }
    defer { try? handle.close() }
    guard let head = try? handle.read(upToCount: 12), head.count == 12 else { return .incomplete }
    let b = [UInt8](head)
    guard b.contains(where: { $0 != 0 }) else { return .incomplete }
    guard b[0] == 0x50 && b[1] == 0x41 && b[2] == 0x43 && b[3] == 0x4B else { return .invalid }
    let dirOffset = UInt64(b[4]) | (UInt64(b[5]) << 8) | (UInt64(b[6]) << 16) | (UInt64(b[7]) << 24)
    let dirSize = UInt64(b[8]) | (UInt64(b[9]) << 8) | (UInt64(b[10]) << 16) | (UInt64(b[11]) << 24)
    guard dirSize > 0, dirOffset + dirSize <= UInt64(fileSize) else { return .incomplete }
    guard dirOffset >= 12, dirSize % 64 == 0 else {
      return .invalid
    }
    guard let required = requireEntry?.lowercased() else { return .verified }
    guard dirSize < 1_048_576 else { return .invalid }
    do {
      try handle.seek(toOffset: dirOffset)
      guard let dirData = try handle.read(upToCount: Int(dirSize)), dirData.count == Int(dirSize) else { return .incomplete }
      let bytes = [UInt8](dirData)
      guard bytes[0] != 0 else { return .incomplete }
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
            return .verified
          }
        }
      }
    } catch {
      return .incomplete
    }
    return .invalid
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
  @Published private(set) var starting = false
  @Published private(set) var game: Q1NativeGame {
    didSet { if game != .quakeWorld { lastSingleGame = game } }
  }
  @Published private(set) var singleProbe: Q1NativeSinglePlayer?
  @Published private(set) var probingSingle = false
  @Published private(set) var importingSingle = false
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
  private var lastSingleGame: Q1NativeGame?
  private var singleImportProcess: Process?
  private var singleProbeTask: Task<Void, Never>?
  private var singleImportCanceled = false
  private var staleUpTo = 0

  init(script: URL?) {
    self.script = script
    preview = false
    status = [:]
    loaded = false
    choice = .depot
    phase = .choices
    steamApp = .absent
    depotSnapshot = Q1NativeDepotSnapshot()
    game = .quakeWorld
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
    openedOn: Source? = nil,
    singleProbe: Q1NativeSinglePlayer? = nil,
    probingSingle: Bool = false,
    importingSingle: Bool = false,
    starting: Bool = false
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
    self.singleProbe = singleProbe
    self.probingSingle = probingSingle
    self.importingSingle = importingSingle
    self.starting = starting
    let plan = Q1NativeLaunchPlan(status: status)
    self.game = plan.game
    self.metalHUD = plan.metalHUD
    self.frameCap = plan.frameCap
    self.skipLauncher = status["pref_skip_launcher"] == "1"
    self.debugLogging = plan.debugLogging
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
  var singleImportRunning: Bool { importingSingle || status["sp_busy"] == "import" }
  var fetching: Bool { using || starting || singleImportRunning || !busyState.isEmpty }

  var isSingle: Bool { game != .quakeWorld }
  var single: Q1NativeSinglePlayer {
    choice == .folder ? singleProbe ?? Q1NativeSinglePlayer(status: status) : Q1NativeSinglePlayer(status: status)
  }
  var singleGame: Q1NativeGame { single.resolve(game) }
  var singleReady: Bool { single.installed.contains(singleGame) }
  var singleImport: Q1NativeGame? { probingSingle ? nil : single.nextImport(for: singleGame) }
  var singleImportArguments: [String]? { singleImport.flatMap(single.importArguments) }
  private var readsSingle: Bool { !loaded || isSingle || singleImportRunning }

  var singleProgress: Q1NativeByteProgress? {
    guard let done = Int64(status["sp_import_bytes"] ?? ""),
          let total = Int64(status["sp_import_total"] ?? ""), total > 0 else { return nil }
    return Q1NativeByteProgress(done: min(done, total), total: total)
  }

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
    let withSingle = readsSingle
    Task {
      let values = await Self.readStatus(script: script, withSingle: withSingle)
      refreshing = false
      guard !values.isEmpty, number > staleUpTo else { return }
      applyStatus(values, generation: generation, withSingle: withSingle)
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

  private static func readStatus(script: URL, withSingle: Bool) async -> [String: String] {
    let env = ProcessInfo.processInfo.environment
    async let source = Backend.capture(script: script, arguments: ["source"], environment: env)
    async let single = withSingle ? singleStatus(script: script, arguments: ["sp", "status"]) : [:]
    let values = Backend.values(await source)
    let singleValues = await single
    return values.isEmpty ? [:] : values.merging(singleValues) { $1 }
  }

  private static func singleStatus(script: URL, arguments: [String]) async -> [String: String] {
    let output = await Backend.capture(script: script, arguments: arguments, environment: ProcessInfo.processInfo.environment)
    return Backend.values(output).filter { $0.key.hasPrefix("sp_") }
  }

  private func applyStatus(_ values: [String: String], generation: Int, withSingle: Bool) {
    guard !values.isEmpty else { return }
    let first = !loaded
    status = withSingle ? values : values.merging(status.filter { $0.key.hasPrefix("sp_") }) { $1 }
    loaded = true
    if generation == prefsGeneration && !hasPendingPrefsSave {
      if let rawGame = values["pref_game"] {
        let saved = Q1NativeGame(rawGame) ?? .quakeWorld
        if game != saved { game = saved }
      }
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
    importFinishedDepot()
  }

  func choose(_ next: Q1NativeGame) {
    guard loaded, !fetching, playing == nil, game != next else { return }
    game = next
    problem = nil
    queuePrefUpdate(key: "game", value: next.id)
    refresh()
  }

  func chooseSinglePlayer() {
    guard !isSingle else { return }
    choose(lastSingleGame ?? single.firstChoice)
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
      self.prefsGeneration += 1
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
      let withSingle = readsSingle
      let values = await Self.readStatus(script: script, withSingle: withSingle)
      applyStatus(values, generation: generation, withSingle: withSingle)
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
      let withSingle = readsSingle
      let values = await Self.readStatus(script: script, withSingle: withSingle)
      applyStatus(values, generation: generation, withSingle: withSingle)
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
    panel.canChooseFiles = !isSingle
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = isSingle ? "Choose the folder that contains your Quake files." : "Choose a Quake folder or pak1.pak."
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    if isSingle {
      probeSingle(url.path)
    } else {
      look(at: url.path)
    }
  }

  func probeSingle(_ folder: String) {
    guard !preview, let script else { return }
    dropSingleProbe()
    choice = .folder
    problem = nil
    probingSingle = true
    singleProbeTask = Task {
      let values = await Self.singleStatus(script: script, arguments: ["sp", "probe", folder])
      guard !Task.isCancelled else { return }
      singleProbe = Q1NativeSinglePlayer(status: values, folder: folder)
      probingSingle = false
    }
  }

  func dropSingleProbe() {
    singleProbeTask?.cancel()
    singleProbeTask = nil
    singleProbe = nil
    probingSingle = false
  }

  func chooseMod() {
    guard playing == nil, !fetching else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose an unpacked Quake mod folder."
    panel.prompt = "Add"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    addMod(from: url.path)
  }

  func addMod(from folder: String) {
    let flavors = single.modFlavors
    guard var flavor = flavors.first else { return }
    if case .single(let current, _) = singleGame, flavors.contains(current) { flavor = current }
    let name = Q1NativeSinglePlayer.modName(for: (folder as NSString).lastPathComponent)
    runSingleImport(["sp", "mod", flavor.rawValue, folder, name]) { [weak self] output in
      guard let self, let added = Q1NativeGame(Backend.values(output)["sp_mod"] ?? "") else { return }
      self.choose(added)
    }
  }

  func importSingle(thenPlay: Bool) {
    guard let wanted = singleImport, let arguments = singleImportArguments else { return }
    runSingleImport(arguments) { [weak self] _ in
      guard let self else { return }
      let opened = self.phase == .depotGuide
      self.phase = .choices
      if opened { self.activateWindow() }
      if !self.single.installed.contains(wanted) {
        self.problem = "These files were imported without the game you chose. Check them and try again."
        return
      }
      self.choose(wanted)
      if thenPlay { self.playSingle() }
    }
  }

  func cancelSingleImport() {
    guard let singleImportProcess else { return }
    singleImportCanceled = true
    Backend.stop(singleImportProcess)
  }

  private func importFinishedDepot() {
    guard phase == .depotGuide, isSingle, !fetching, problem == nil, !single.isDownloading,
          singleImportArguments != nil else { return }
    importSingle(thenPlay: false)
  }

  private func runSingleImport(_ arguments: [String], completion: @escaping @MainActor (String) -> Void) {
    guard !preview, !fetching, playing == nil, let script else { return }
    problem = nil
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = [script.path] + arguments
    process.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
      try process.run()
    } catch {
      problem = "The import could not be started: \(error.localizedDescription)"
      return
    }
    singleImportProcess = process
    singleImportCanceled = false
    importingSingle = true
    Task {
      let (output, code) = await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          let data = pipe.fileHandleForReading.readDataToEndOfFile()
          process.waitUntilExit()
          continuation.resume(returning: (String(decoding: data, as: UTF8.self), process.terminationStatus))
        }
      }
      let generation = prefsGeneration
      let values = await Self.readStatus(script: script, withSingle: true)
      staleUpTo = asked
      applyStatus(values, generation: generation, withSingle: true)
      singleImportProcess = nil
      importingSingle = false
      if code == 0 {
        dropSingleProbe()
        completion(output)
      } else if singleImportCanceled {
        phase = .choices
      } else {
        problem = Self.singleReason(in: output)
      }
    }
  }

  private static func singleReason(in output: String) -> String {
    guard let line = Backend.reason(in: output) else { return "The files could not be imported." }
    let reason = line.hasPrefix("q1-sp: ") ? String(line.dropFirst(7)) : line
    return reason.prefix(1).uppercased() + reason.dropFirst() + (reason.hasSuffix(".") ? "" : ".")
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
      if !isSingle { startDepotWatcher() }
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
    if isSingle {
      importSingle(thenPlay: false)
    } else {
      startDepotWatcher()
    }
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
    if isSingle {
      guard !fetching, !isConfigBusy else { return }
      playSingle()
      return
    }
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

  private func playSingle() {
    let chosen = singleGame
    choose(chosen)
    if single.installed.contains(chosen) {
      problem = nil
      becomeTheGame()
    } else {
      importSingle(thenPlay: true)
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

  static func applyLaunchEnvironment(_ plan: Q1NativeLaunchPlan, environment env: [String: String]) {
    if plan.metalHUD {
      setenv("MTL_HUD_ENABLED", "1", 1)
    } else {
      unsetenv("MTL_HUD_ENABLED")
    }
    for name in [
      "Q1M_FPS", "Q1M_FPS_IN_ARGS", "Q1M_LAUNCH_ARGS", "Q1M_STATS", "Q1M_FLIP_TRACE", "Q1M_DEBUG",
      "Q1M_SP_FLAVOR", "Q1M_SP_GAME",
    ] {
      unsetenv(name)
    }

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
    let logs = logsDir as NSString
    if case .single(let flavor, let name) = plan.game {
      unsetenv("Q1M_VIDEO")
      setenv("Q1M_SP_FLAVOR", flavor.rawValue, 1)
      setenv("Q1M_SP_GAME", name, 1)
      rotateLogFile(atPath: logs.appendingPathComponent("q1-metal-sp.log"))
      return
    }
    setenv("Q1M_FPS", plan.frameCap.rawValue, 1)
    setenv("Q1M_FPS_IN_ARGS", "1", 1)
    setenv("Q1M_LAUNCH_ARGS", launchArguments(frameCap: plan.frameCap, debugLogging: plan.debugLogging), 1)
    rotateLogFile(atPath: logs.appendingPathComponent("q1-metal.log"))
    if plan.debugLogging {
      let flipTrace = logs.appendingPathComponent("flip-trace.log")
      rotateLogFile(atPath: flipTrace)
      setenv("Q1M_STATS", "1000", 1)
      setenv("Q1M_FLIP_TRACE", flipTrace, 1)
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
      starting = true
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
    Q1NativeLaunchPlan(
      game: singleGame, metalHUD: metalHUD, frameCap: frameCap, debugLogging: debugLogging
    ).start()
    playing = nil
    starting = false
    problem = "\(Q1NativeArt.name) could not be started: \(String(cString: strerror(errno)))."
    start()
  }
}
