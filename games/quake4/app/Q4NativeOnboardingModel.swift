import AppKit
import Foundation
import SwiftUI

enum Q4NativeArt {
  static let gameID = "quake4"
  static let name = "Quake 4"
  static let depotCoreCommand = "download_depot 2210 2211"
  static let depotLangCommand = "download_depot 2210 2213"
  static let steamConsoleURL = URL(string: "steam://open/console")!
  static let getSteamURL = URL(string: "https://store.steampowered.com/about/")!
  static let requiredCorePakCount = 22
}

struct Q4NativeDepotSnapshot: Equatable, Sendable {
  var depotExists = false
  var corePaksFound = 0
  var corePaksValid = 0
  var coreBytes: Int64 = 0
  var coreStable = false
  var langPakName: String? = nil
  var langBytes: Int64 = 0
  var langValid = false
  var langStable = false
  var hasTempFiles = false
  var coreOnlyStableSeconds: TimeInterval = 0
  var depotURL: URL? = nil

  var coreReady: Bool {
    corePaksValid >= Q4NativeArt.requiredCorePakCount && coreStable && !hasTempFiles
  }
  var langReady: Bool { langValid && langStable && !hasTempFiles }
  var allReady: Bool { coreReady && langReady }

  var checks: [LauncherFileCheckRow] {
    func row(_ id: String, _ title: String, present: Bool, ready: Bool, invalid: Bool) -> LauncherFileCheckRow {
      let waiting = !present && !hasTempFiles
      return .init(id: id, filename: title,
                   statusText: ready ? "Verified" : invalid ? "Invalid" : waiting ? "Waiting" : "Downloading",
                   state: ready ? .done : invalid ? .failed : waiting ? .pending : .current)
    }
    let settled = !hasTempFiles && coreStable && (langPakName == nil || langStable)
    return [
      row("core", "Game files (\(corePaksValid)/22)", present: corePaksFound > 0, ready: coreReady, invalid: settled && !coreReady),
      row("lang", "Language pack", present: langPakName != nil, ready: langReady, invalid: settled && langStable && !langValid),
    ]
  }
}

@MainActor
private final class Q4NativeDepotWatcher {
  private struct CandidateState {
    var core = LauncherPackStability()
    var lang = LauncherPackStability()
    var coreReadySince: Date?
    var zipValidCache: [String: (Int64, TimeInterval, LauncherPackState)] = [:]
  }

  private let rootURLs: [URL]
  private let stabilitySeconds: TimeInterval
  private let onUpdate: @MainActor (Q4NativeDepotSnapshot) -> Void

  private var pollTimer: Timer?
  private let watches = LauncherFolderWatches()
  private var candidateStates: [String: CandidateState] = [:]

  init(
    rootURLs: [URL],
    stabilitySeconds: TimeInterval = LauncherWatchTiming.current.stability,
    onUpdate: @escaping @MainActor (Q4NativeDepotSnapshot) -> Void
  ) {
    self.rootURLs = rootURLs
    self.stabilitySeconds = stabilitySeconds
    self.onUpdate = onUpdate
  }

  func start() {
    stop()
    poll()
    pollTimer = Timer.scheduledTimer(withTimeInterval: LauncherWatchTiming.current.poll, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll() }
    }
  }

  func stop() {
    pollTimer?.invalidate()
    pollTimer = nil
    watches.stop()
    candidateStates.removeAll()
  }

  isolated deinit {
    stop()
  }

  private func armFileSystemWatches() {
    let fm = FileManager.default
    for rootURL in rootURLs {
      var candidates: [URL] = [
        rootURL,
        rootURL.appendingPathComponent("q4base"),
        rootURL.appendingPathComponent("depot_2211"),
        rootURL.appendingPathComponent("depot_2211/q4base"),
        rootURL.appendingPathComponent("depot_2213"),
        rootURL.appendingPathComponent("depot_2213/q4base"),
        rootURL.deletingLastPathComponent(),
      ]
      if let entries = try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil) {
        for entry in entries where entry.lastPathComponent.hasPrefix("depot_") {
          candidates.append(entry)
          candidates.append(entry.appendingPathComponent("q4base"))
        }
      }
      watches.arm(candidates, above: rootURL) { [weak self] in self?.poll() }
    }
  }

  private func poll() {
    armFileSystemWatches()
    let now = Date()
    var best = Q4NativeDepotSnapshot()
    var hasBest = false
    for rootURL in rootURLs {
      let snap = pollCandidate(rootURL, now: now)
      if !hasBest || isBetter(snap, than: best) {
        best = snap
        hasBest = true
      }
    }
    onUpdate(best)
  }

  private func isBetter(_ candidate: Q4NativeDepotSnapshot, than current: Q4NativeDepotSnapshot) -> Bool {
    if candidate.allReady != current.allReady { return candidate.allReady }
    if candidate.coreReady != current.coreReady { return candidate.coreReady }
    if candidate.corePaksValid != current.corePaksValid { return candidate.corePaksValid > current.corePaksValid }
    if candidate.coreBytes != current.coreBytes { return candidate.coreBytes > current.coreBytes }
    if candidate.langReady != current.langReady { return candidate.langReady }
    if candidate.depotExists != current.depotExists { return candidate.depotExists }
    return false
  }

  private func q4baseSearchDirs(under rootURL: URL) -> [URL] {
    let fm = FileManager.default
    var dirs: [URL] = []
    let directQ4Base = rootURL.appendingPathComponent("q4base")
    if fm.fileExists(atPath: directQ4Base.path) {
      dirs.append(directQ4Base)
    }
    if let entries = try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil) {
      for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
        guard entry.lastPathComponent.hasPrefix("depot_") else { continue }
        let sub = entry.appendingPathComponent("q4base")
        if fm.fileExists(atPath: sub.path) {
          dirs.append(sub)
        }
        dirs.append(entry)
      }
    }
    dirs.append(rootURL)
    return dirs
  }

  private func pollCandidate(_ rootURL: URL, now: Date) -> Q4NativeDepotSnapshot {
    let fm = FileManager.default
    let key = rootURL.path
    var state = candidateStates[key] ?? CandidateState()
    var snap = Q4NativeDepotSnapshot()
    var isDir: ObjCBool = false
    snap.depotExists = fm.fileExists(atPath: rootURL.path, isDirectory: &isDir) && isDir.boolValue

    guard snap.depotExists else {
      candidateStates.removeValue(forKey: key)
      return snap
    }

    snap.depotURL = rootURL
    let searchDirs = q4baseSearchDirs(under: rootURL)
    snap.hasTempFiles = searchDirs.contains { containsTempFiles(in: $0) }

    var stamps: [(Int64, TimeInterval)] = []
    var packs: [LauncherPackState] = []
    for idx in 1...Q4NativeArt.requiredCorePakCount {
      let target = String(format: "pak%03d.pk4", idx)
      guard let url = locateFile(named: target, in: searchDirs), let info = statInfo(url) else {
        packs.append(.absent)
        continue
      }
      snap.corePaksFound += 1
      snap.coreBytes += info.size
      stamps.append(info)
      let pack = packState(url, info: info, state: &state)
      packs.append(pack)
      if pack == .verified { snap.corePaksValid += 1 }
    }
    snap.coreStable = state.core.update(stamps: stamps, packs: packs, hasTempFiles: snap.hasTempFiles,
                                        now: now, interval: stabilitySeconds)

    if let langURL = locateBaseLangPak(in: searchDirs), let info = statInfo(langURL) {
      snap.langPakName = langURL.lastPathComponent
      snap.langBytes = info.size
      let pack = packState(langURL, info: info, state: &state)
      snap.langValid = pack == .verified
      snap.langStable = state.lang.update(stamps: [info], packs: [pack], hasTempFiles: snap.hasTempFiles,
                                          now: now, interval: stabilitySeconds)
    } else {
      state.lang = LauncherPackStability()
    }

    if snap.coreReady && !snap.allReady {
      if state.coreReadySince == nil { state.coreReadySince = now }
      snap.coreOnlyStableSeconds = now.timeIntervalSince(state.coreReadySince ?? now)
    } else {
      state.coreReadySince = nil
      snap.coreOnlyStableSeconds = 0
    }

    candidateStates[key] = state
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

  private func locateBaseLangPak(in dirs: [URL]) -> URL? {
    let fm = FileManager.default
    for dir in dirs {
      guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
      for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
        let low = entry.lastPathComponent.lowercased()
        guard low.hasPrefix("zpak_"), low.hasSuffix(".pk4") else { continue }
        let stem = String(low.dropFirst(5).dropLast(4))
        if !stem.isEmpty && stem.allSatisfy({ $0.isLetter }) {
          return entry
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

  private func packState(
    _ url: URL,
    info: (size: Int64, mtime: TimeInterval),
    state: inout CandidateState
  ) -> LauncherPackState {
    let key = url.path
    if let cached = state.zipValidCache[key], cached.0 == info.size, cached.1 == info.mtime {
      return cached.2
    }
    let pack = zipState(url, fileSize: info.size)
    state.zipValidCache[key] = (info.size, info.mtime, pack)
    return pack
  }

  private func zipState(_ url: URL, fileSize: Int64) -> LauncherPackState {
    guard fileSize >= 22, let handle = try? FileHandle(forReadingFrom: url) else { return .incomplete }
    defer { try? handle.close() }
    guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return .incomplete }
    let hb = [UInt8](head)
    guard hb[0] == 0x50 && hb[1] == 0x4B && hb[2] == 0x03 && hb[3] == 0x04 else { return .invalid }
    let tailLen = min(fileSize, 65_557)
    let tailOffset = UInt64(fileSize - tailLen)
    do {
      try handle.seek(toOffset: tailOffset)
      guard let tail = try handle.read(upToCount: Int(tailLen)), tail.count >= 22 else { return .incomplete }
      let tb = [UInt8](tail)
      for i in stride(from: tb.count - 22, through: 0, by: -1) {
        if tb[i] == 0x50 && tb[i + 1] == 0x4B && tb[i + 2] == 0x05 && tb[i + 3] == 0x06 &&
          i + 22 + Int(tb[i + 20]) + Int(tb[i + 21]) << 8 == tb.count {
          return .verified
        }
      }
    } catch {
      return .incomplete
    }
    return .incomplete
  }
}

enum Q4NativeFrameCap: String, CaseIterable, Hashable {
  case config = "config"
  case fps125 = "125"
  case fps240 = "240"
  case uncapped = "uncapped"

  var label: String {
    switch self {
    case .config: return "Config"
    case .fps125: return "125"
    case .fps240: return "240"
    case .uncapped: return "Uncapped"
    }
  }

  var launchArgs: String? {
    switch self {
    case .config: return nil
    case .fps125: return "+set com_maxfps 125"
    case .fps240: return "+set com_maxfps 240"
    case .uncapped: return "+set com_maxfps 0"
    }
  }
}

@MainActor
final class Q4NativeOnboardingModel: ObservableObject {
  enum Source: String {
    case depot, steam, folder
  }

  enum SteamAppState: String, Equatable {
    case running, stopped, absent
  }

  enum Phase: Equatable {
    case choices
    case depotGuide
  }

  enum CopyTarget: Equatable {
    case core, lang
  }

  @Published var status: [String: String]
  @Published var loaded: Bool
  @Published var choice: Source
  @Published var phase: Phase
  @Published var steamApp: SteamAppState
  @Published var depotSnapshot: Q4NativeDepotSnapshot
  @Published var copiedTarget: CopyTarget? = nil
  @Published var openingSteam = false
  @Published var playing: Source?
  @Published var problem: String?
  @Published var metalHUD: Bool
  @Published var frameCap: Q4NativeFrameCap
  @Published var skipLauncher: Bool
  @Published var debugLogging: Bool
  @Published private(set) var collectingLogs = false
  @Published var prefsProblem: String?
  @Published var configProblem: String?
  enum ConfigAction { case importing, applyingStarter }
  @Published private(set) var configAction: ConfigAction?
  enum MapAction { case installingPack, importing }
  @Published private(set) var mapAction: MapAction?
  @Published var mapPackProblem: String?
  @Published var mapImportProblem: String?
  @Published private(set) var checkingFolder = false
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
  var revealFolder: @MainActor (URL) -> Bool = LauncherSteam.reveal
  var openSteamApp: @MainActor (@escaping @MainActor @Sendable (String) -> Void) -> Bool = LauncherSteam.open
  var probeSteamApp: () -> SteamAppState = {
    let running = NSWorkspace.shared.runningApplications.contains { app in
      app.bundleIdentifier == LauncherSteam.bundleID ||
        app.executableURL?.lastPathComponent == "steam_osx"
    }
    if running { return .running }
    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: LauncherSteam.bundleID) != nil ||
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
    Q4NativeOnboardingModel.currentScreenLimit()
  }
  var presentCollectLogsResult: @MainActor (String?, String?) -> Void = { zip, problem in
    Q4NativeOnboardingModel.showCollectLogsAlert(zip: zip, problem: problem)
  }

  private static let steamNotInstalledProblem = "Steam is not installed on this Mac. Install Steam first, then open Steam's console."

  private let script: URL?
  private let preview: Bool
  private var timer: Timer?
  private var copyResetTask: Task<Void, Never>?
  private var workspaceObservers: [NSObjectProtocol] = []
  private var watcher: Q4NativeDepotWatcher?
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
    depotSnapshot = Q4NativeDepotSnapshot()
    metalHUD = false
    frameCap = .fps240
    skipLauncher = false
    debugLogging = false
  }

  init(
    status: [String: String],
    choice: Source? = nil,
    phase: Phase = .choices,
    steamApp: SteamAppState = .running,
    depotSnapshot: Q4NativeDepotSnapshot = Q4NativeDepotSnapshot(),
    copiedTarget: CopyTarget? = nil,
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
    self.copiedTarget = copiedTarget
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
    self.frameCap = Q4NativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .fps240
    self.skipLauncher = status["pref_skip_launcher"] == "1"
    self.debugLogging = status["pref_debug_logging"] == "1"
  }

  private static var homeDirectoryPath: String {
    if let envHome = ProcessInfo.processInfo.environment["HOME"], !envHome.isEmpty {
      return envHome
    }
    return NSHomeDirectory()
  }

  private static var defaultSteamAppBundleDepotRootURL: URL {
    URL(fileURLWithPath: homeDirectoryPath)
      .appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2210")
  }

  private static var defaultSteamLegacyDepotRootURL: URL {
    URL(fileURLWithPath: homeDirectoryPath)
      .appendingPathComponent("Library/Application Support/Steam/steamapps/content/app_2210")
  }

  private static var defaultSteamLibraryURL: URL {
    URL(fileURLWithPath: homeDirectoryPath)
      .appendingPathComponent("Library/Application Support/Steam/steamapps/common/Quake 4")
  }

  var depotCandidateURLs: [URL] {
    if let env = ProcessInfo.processInfo.environment["Q4M_STEAM_DEPOT"], !env.isEmpty {
      return [URL(fileURLWithPath: env)]
    }
    var raw: [URL] = []
    if let fromStatus = status["depot_dir"], !fromStatus.isEmpty {
      raw.append(URL(fileURLWithPath: fromStatus))
    }
    raw.append(Self.defaultSteamAppBundleDepotRootURL)
    raw.append(Self.defaultSteamLegacyDepotRootURL)
    raw.append(Self.defaultSteamLibraryURL)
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
    depotCandidateURLs.first ?? Self.defaultSteamAppBundleDepotRootURL
  }

  var hasScript: Bool { preview || script != nil }
  var depotState: String { status["depot"] ?? "absent" }
  var depotFound: Bool {
    depotState == "found" || status["depot_copied"] == "1"
  }
  var depotCoreCount: Int { Int(status["depot_core_paks"] ?? "") ?? depotSnapshot.corePaksValid }
  var bottleFound: Bool { status["steam"] == "found" }
  var bottleDir: String { status["steam_dir"] ?? "" }
  var dataHasLangPak: Bool { status["data_lang_pak"] == "1" }

  private var folderLines: [String: String] { looked ?? status }
  var folder: String? { folderLines["folder"].flatMap { $0.isEmpty ? nil : $0 } }
  var folderState: String { folderLines["folder_state"] ?? "none" }
  var folderMessage: String { folderLines["folder_message"] ?? "" }
  var folderHasLangPak: Bool { folderLines["folder_lang_pak"] == "1" }

  var readyOn: Source? { status["ready"] == "1" ? Source(rawValue: status["source"] ?? "") : nil }
  var inUse: Source? { openedOn != nil && openedOn == readyOn ? openedOn : nil }
  var fetching: Bool { using || !(status["busy"] ?? "").isEmpty }

  var importProgress: ByteProgress? {
    guard let done = Int64(status["import_bytes"] ?? ""),
          let total = Int64(status["import_total"] ?? ""), total > 0 else { return nil }
    return ByteProgress(done: min(done, total), total: total)
  }

  var playsAtOnce: Bool { readyOn == choice && !(choice == .folder && looked != nil) }

  var canPlaySelected: Bool {
    if playsAtOnce { return true }
    switch choice {
    case .depot: return depotFound
    case .steam: return bottleFound
    case .folder: return folderState == "ok"
    }
  }

  private func nonEmpty(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
  }

  var inUsePath: String? { nonEmpty(status["in_use_path"]) }
  var inUseLabel: String? { nonEmpty(status["in_use_label"]) }
  var resolvedBasePath: String? { nonEmpty(status["data"]) ?? inUsePath }
  var depotDir: String? { nonEmpty(status["depot_dir"]) }
  var openQ4Commit: String { nonEmpty(status["openq4_commit"]) ?? "a7de5978" }
  var bundledSourceDir: String? {
    if let s = nonEmpty(status["bundle_source_dir"]) { return s }
    if let res = Bundle.main.resourceURL {
      let src = res.appendingPathComponent("source")
      if FileManager.default.fileExists(atPath: src.path) {
        return src.path
      }
    }
    return nil
  }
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
    if bottleDir.contains("/Quakes on Mac/bottle") || bottleDir.contains("Quakes on Mac") { return "Quakes on Mac bottle" }
    if bottleDir.contains("/QL on Mac/bottle") || bottleDir.contains("QL on Mac") { return "QL on Mac bottle" }
    return "Existing Quake 4 install"
  }

  var homeConfigPresent: Bool { status["home_config_present"] == "yes" }
  var homeConfigDir: String? { nonEmpty(status["home_config_dir"]) }
  var detectedConfigDir: String? { nonEmpty(status["detected_config_dir"]) }
  var detectedConfigLabel: String? { nonEmpty(status["detected_config_label"]) }
  var detectedConfigCount: Int { Int(status["detected_config_count"] ?? "") ?? 0 }
  var importedConfigFrom: String? { nonEmpty(status["imported_config_from"]) }
  var starterConfigApplied: Bool { status["starter_config_applied"] == "1" }
  var mapPackInstalled: Bool {
    guard let total = Int(status["map_pack_total"] ?? ""), total > 0 else { return false }
    return status["map_pack_installed"] == String(total)
  }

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
      if now == .running && problem?.hasPrefix("Steam could not be opened") == true {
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
      if let rawFPS = values["pref_fps"], let parsed = Q4NativeFrameCap(rawValue: rawFPS) {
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

  func setFrameCap(_ cap: Q4NativeFrameCap) {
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
      env["Q4M_SCREEN_LIMIT"] = limit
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

  func openBundledSourceFolder() {
    guard !preview else { return }
    guard let dir = bundledSourceDir else { return }
    _ = revealFolder(URL(fileURLWithPath: dir))
  }

  func chooseConfigFile() {
    guard !preview, configAction == nil, mapAction == nil, !fetching, playing == nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a Quake 4 or Q4Max .cfg file or config folder."
    panel.prompt = "Import"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    updateConfig(importing: url.path)
  }

  func importDetectedConfig(completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
    guard let sourceDir = detectedConfigDir else {
      completion(false)
      return
    }
    updateConfig(importing: sourceDir, completion: completion)
  }

  func importConfig(from sourcePath: String, completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
    updateConfig(importing: sourcePath, completion: completion)
  }

  func applyStarterConfig(completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
    updateConfig(importing: nil, completion: completion)
  }

  private func updateConfig(importing sourcePath: String?, completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
    guard !preview, configAction == nil, mapAction == nil, !fetching, playing == nil, let script else {
      completion(false)
      return
    }
    configProblem = nil
    configAction = sourcePath == nil ? .applyingStarter : .importing
    let arguments = sourcePath.map { ["import-config", $0] } ?? ["apply-defaults"]
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: arguments, environment: env)
      let ok = (result.code == 0)
      if !ok {
        let fallback = sourcePath == nil ? "Starter Config could not be applied." : "Config could not be imported."
        configProblem = Backend.reason(in: result.output) ?? fallback
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      configAction = nil
      completion(ok)
    }
  }

  func installMapPack(completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
    updateMaps(importing: nil, completion: completion)
  }

  func chooseMaps(completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
    guard !preview, configAction == nil, mapAction == nil, !fetching, playing == nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a Quake 4 .pk4 map file or a folder of maps."
    panel.prompt = "Import"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    updateMaps(importing: url.path, completion: completion)
  }

  func importMaps(from path: String, completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
    updateMaps(importing: path, completion: completion)
  }

  private func updateMaps(importing path: String?, completion: @escaping @MainActor (Bool) -> Void) {
    guard !preview, configAction == nil, mapAction == nil, !fetching, playing == nil, let script else {
      completion(false)
      return
    }
    mapPackProblem = nil
    mapImportProblem = nil
    mapAction = path == nil ? .installingPack : .importing
    let arguments = path.map { ["import-maps", $0] } ?? ["install-map-pack"]
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: arguments, environment: env)
      let ok = result.code == 0
      if !ok {
        let reason = Backend.reason(in: result.output)
        if path == nil {
          mapPackProblem = reason ?? "The map pack could not be installed."
        } else {
          mapImportProblem = reason ?? "The maps could not be imported."
        }
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      mapAction = nil
      completion(ok)
    }
  }

  func select(_ source: Source) {
    guard playing == nil, !fetching, mapAction == nil else { return }
    choice = source
    problem = nil
    if source == readyOn { looked = nil }
  }

  func chooseFolder() {
    guard playing == nil, !fetching, mapAction == nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a Quake 4 folder, q4base folder, or pak001.pk4."
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    look(at: url.path)
  }

  func look(at path: String, then: @escaping () -> Void = {}) {
    guard !preview, !checkingFolder, let script else { return }
    checkingFolder = true
    choice = .folder
    problem = nil
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: ["check", "folder", path], environment: env)
      checkingFolder = false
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
    guard !fetching, configAction == nil, mapAction == nil, playing == nil else { return }
    problem = nil
    choice = .depot
    autoCloned = false
    autoCloneTriggered = false
    phase = .depotGuide
    copyCommand(.core)
    if !preview {
      refreshSteamApp()
      if steamApp == .absent {
        problem = Self.steamNotInstalledProblem
      } else if !openURL(Q4NativeArt.steamConsoleURL) {
        problem = "Steam could not be opened. Install Steam from store.steampowered.com first."
      }
      startDepotWatcher()
    }
  }

  func openGetSteam() {
    guard !preview else { return }
    problem = nil
    if !openURL(Q4NativeArt.getSteamURL) {
      problem = "Could not open store.steampowered.com."
    }
  }

  func copyCommand(_ target: CopyTarget) {
    let text = target == .core ? Q4NativeArt.depotCoreCommand : Q4NativeArt.depotLangCommand
    if !preview {
      copyToClipboard(text)
    }
    copiedTarget = target
    copyResetTask?.cancel()
    copyResetTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 2_400_000_000)
      guard !Task.isCancelled else { return }
      self?.copiedTarget = nil
    }
  }

  func reopenSteamConsole() {
    guard !preview else { return }
    problem = nil
    if !openURL(Q4NativeArt.steamConsoleURL) {
      problem = "Steam could not be opened. Install Steam from store.steampowered.com first."
    }
  }

  func triggerOpenSteam() {
    guard !preview else { return }
    problem = nil
    openingSteam = true
    if !openSteamApp({ [weak self] in self?.steamFailedToOpen($0) }) {
      openingSteam = false
      problem = "Steam was not found in Applications."
    }
  }

  private func steamFailedToOpen(_ reason: String) {
    openingSteam = false
    problem = "Steam could not be opened: \(reason)"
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
    guard phase == .depotGuide, depotSnapshot.coreReady, !fetching else { return }
    autoCloneTriggered = true
    var extra: [String] = []
    if !depotSnapshot.langReady { extra.append("--no-lang") }
    runImport(.depot, extraArgs: extra, depotOverride: depotSnapshot.depotURL) { [weak self] ok in
      guard let self else { return }
      if ok {
        self.watcher?.stop()
        self.watcher = nil
        self.openedOn = .depot
        self.autoCloned = true
        self.phase = .choices
        self.activateWindow()
      }
    }
  }

  private func startDepotWatcher() {
    watcher?.stop()
    let w = Q4NativeDepotWatcher(rootURLs: depotCandidateURLs) { [weak self] snapshot in
      guard let self else { return }
      self.depotSnapshot = snapshot
      if snapshot.allReady && !self.autoCloneTriggered {
        self.importDepotAvailable()
      }
    }
    watcher = w
    w.start()
  }

  func play() {
    guard playing == nil, !fetching, configAction == nil, mapAction == nil, canPlaySelected else { return }
    problem = nil
    if playsAtOnce {
      becomeTheGame()
      return
    }
    playing = choice
    runImport(choice, folder: choice == .folder ? folder : nil) { [weak self] ok in
      guard let self else { return }
      guard ok else { self.playing = nil; return }
      self.verdictFrom = self.asked + 1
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
    env.removeValue(forKey: "Q4M_IMPORT_CONFIG")
    if source == .depot, let depotOverride {
      env["Q4M_STEAM_DEPOT"] = depotOverride.path
    }
    Task {
      let result = await Backend.run(script: script, arguments: args, environment: env)
      using = false
      let ok = (result.code == 0)
      if !ok {
        problem = Backend.reason(in: result.output) ?? "The game's files could not be imported."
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
    frameCap: Q4NativeFrameCap,
    debugLogging: Bool = false,
    environment: [String: String]? = nil
  ) {
    if metalHUD {
      setenv("MTL_HUD_ENABLED", "1", 1)
    } else {
      unsetenv("MTL_HUD_ENABLED")
    }
    if let args = frameCap.launchArgs {
      setenv("Q4M_LAUNCH_ARGS", args, 1)
    } else {
      unsetenv("Q4M_LAUNCH_ARGS")
    }
    if debugLogging {
      let env = environment ?? ProcessInfo.processInfo.environment
      let logsDir: String
      if let q4Logs = env["Q4M_LOGS"], !q4Logs.isEmpty {
        logsDir = q4Logs
      } else if let qom = env["QOM_LOGS"], !qom.isEmpty {
        logsDir = qom
      } else if let ql = env["QL_LOGS"], !ql.isEmpty {
        logsDir = ql
      } else {
        logsDir = URL(fileURLWithPath: Self.homeDirectoryPath)
          .appendingPathComponent("Library/Logs/Quakes on Mac").path
      }
      try? FileManager.default.createDirectory(atPath: logsDir, withIntermediateDirectories: true)
      rotateLogFile(atPath: (logsDir as NSString).appendingPathComponent("q4-metal.log"))
      rotateLogFile(atPath: (logsDir as NSString).appendingPathComponent("q4-flip-trace.log"))
      let flipTrace = (logsDir as NSString).appendingPathComponent("q4-flip-trace.log")
      setenv("Q4M_DEBUG", "1", 1)
      setenv("Q4M_STATS", "1000", 1)
      setenv("Q4M_FLIP_TRACE", flipTrace, 1)
    } else {
      unsetenv("Q4M_DEBUG")
      unsetenv("Q4M_STATS")
      unsetenv("Q4M_FLIP_TRACE")
    }
  }

  private func becomeTheGame() {
    guard !preview else { return }
    if applauncher_is_window() == 0 {
      playing = nil
      problem = "This window was opened by itself, not by \(Q4NativeArt.name): there is no game to start from here."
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
    let reason = String(cString: strerror(errno))
    playing = nil
    problem = "\(Q4NativeArt.name) could not be started: \(reason)."
    start()
  }
}
