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
  static let steamBundleID = "com.valvesoftware.steam"
  static let requiredCorePakCount = 22

  static let header = HeaderArt(
    name: name,
    hero: ArtPlacement(
      file: "q4-steam-library-hero.jpg",
      box: CGRect(x: 0, y: 0, width: 760, height: 176),
      image: CGRect(x: -10, y: -12, width: 780, height: 252)
    ),
    logo: ArtPlacement(
      file: "q4-steam-logo.png",
      box: CGRect(x: 24, y: 106, width: 230, height: 45),
      image: CGRect(x: -8.07, y: -47.16, width: 246.33, height: 138.63)
    )
  )

  static let unofficial = "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake 4 is a trademark of id Software LLC."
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

  var coreFraction: Double {
    let target = Double(Q4NativeArt.requiredCorePakCount)
    guard target > 0 else { return 0 }
    return min(max(Double(corePaksValid) / target, 0), 1)
  }
}

private final class Q4NativeDepotWatcher {
  private struct CandidateState {
    var lastCoreStamp: (Int, Int64, TimeInterval)?
    var coreFirstStableAt: Date?
    var lastLangStamp: (Int64, TimeInterval)?
    var langFirstStableAt: Date?
    var coreReadySince: Date?
    var zipValidCache: [String: (Int64, TimeInterval, Bool)] = [:]
  }

  private let rootURLs: [URL]
  private let stabilitySeconds: TimeInterval
  private let onUpdate: @MainActor (Q4NativeDepotSnapshot) -> Void

  private var pollTimer: Timer?
  private var fsSources: [DispatchSourceFileSystemObject] = []
  private var watchedPaths: Set<String> = []
  private var candidateStates: [String: CandidateState] = [:]

  init(
    rootURLs: [URL],
    stabilitySeconds: TimeInterval = 1.0,
    onUpdate: @escaping @MainActor (Q4NativeDepotSnapshot) -> Void
  ) {
    self.rootURLs = rootURLs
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
      var walk = rootURL.deletingLastPathComponent()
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
    var best = Q4NativeDepotSnapshot()
    var hasBest = false
    for rootURL in rootURLs {
      let snap = pollCandidate(rootURL, now: now)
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

    var coreFound = 0
    var coreValid = 0
    var coreBytes: Int64 = 0
    var maxCoreMtime: TimeInterval = 0

    for idx in 1...Q4NativeArt.requiredCorePakCount {
      let target = String(format: "pak%03d.pk4", idx)
      if let url = locateFile(named: target, in: searchDirs), let info = statInfo(url) {
        coreFound += 1
        coreBytes += info.size
        if info.mtime > maxCoreMtime { maxCoreMtime = info.mtime }
        if info.size >= 22 && cachedZipComplete(url, info: info, state: &state) {
          coreValid += 1
        }
      }
    }
    snap.corePaksFound = coreFound
    snap.corePaksValid = coreValid
    snap.coreBytes = coreBytes

    let coreComplete = !snap.hasTempFiles && coreValid >= Q4NativeArt.requiredCorePakCount
    let coreStamp = (coreValid, coreBytes, maxCoreMtime)
    if coreComplete, let prev = state.lastCoreStamp, prev.0 == coreStamp.0, prev.1 == coreStamp.1, prev.2 == coreStamp.2 {
      if state.coreFirstStableAt == nil { state.coreFirstStableAt = now }
    } else {
      state.coreFirstStableAt = coreComplete ? now : nil
    }
    state.lastCoreStamp = coreStamp
    snap.coreStable = state.coreFirstStableAt.map { now.timeIntervalSince($0) >= stabilitySeconds } ?? false

    if let langURL = locateBaseLangPak(in: searchDirs), let info = statInfo(langURL) {
      snap.langPakName = langURL.lastPathComponent
      snap.langBytes = info.size
      snap.langValid = info.size >= 22 && cachedZipComplete(langURL, info: info, state: &state)
      if !snap.hasTempFiles && snap.langValid, let prev = state.lastLangStamp, prev.0 == info.size, prev.1 == info.mtime {
        if state.langFirstStableAt == nil { state.langFirstStableAt = now }
      } else {
        state.langFirstStableAt = (!snap.hasTempFiles && snap.langValid) ? now : nil
      }
      state.lastLangStamp = (info.size, info.mtime)
      snap.langStable = state.langFirstStableAt.map { now.timeIntervalSince($0) >= stabilitySeconds } ?? false
    } else {
      state.lastLangStamp = nil
      state.langFirstStableAt = nil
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

  private func cachedZipComplete(
    _ url: URL,
    info: (size: Int64, mtime: TimeInterval),
    state: inout CandidateState
  ) -> Bool {
    let key = url.path
    if let cached = state.zipValidCache[key], cached.0 == info.size, cached.1 == info.mtime {
      return cached.2
    }
    let valid = hasCompleteZip(url, fileSize: info.size)
    state.zipValidCache[key] = (info.size, info.mtime, valid)
    return valid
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
  @Published private(set) var importingConfig = false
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
  var revealFolder: (URL) -> Bool = { url in
    if !FileManager.default.fileExists(atPath: url.path) {
      try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    NSWorkspace.shared.activateFileViewerSelecting([url])
    return true
  }
  var openSteamApp: () -> Bool = {
    if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Q4NativeArt.steamBundleID) {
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
  var probeSteamApp: () -> SteamAppState = {
    let running = NSWorkspace.shared.runningApplications.contains { app in
      app.bundleIdentifier == Q4NativeArt.steamBundleID ||
        app.executableURL?.lastPathComponent == "steam_osx"
    }
    if running { return .running }
    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: Q4NativeArt.steamBundleID) != nil ||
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
    self.importingConfig = importingConfig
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

  var depotState: String { status["depot"] ?? "absent" }
  var depotFound: Bool {
    depotState == "found" || status["depot_copied"] == "1" || depotSnapshot.allReady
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
  var openQ4Commit: String { nonEmpty(status["openq4_commit"]) ?? "0416c1e5" }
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
    guard !preview, !importingConfig, !fetching, playing == nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a Quake 4 or Q4Max .cfg file or config folder."
    panel.prompt = "Import"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    importConfig(from: url.path)
  }

  func importDetectedConfig(completion: @escaping (Bool) -> Void = { _ in }) {
    guard let sourceDir = detectedConfigDir else {
      completion(false)
      return
    }
    importConfig(from: sourceDir, completion: completion)
  }

  func importConfig(from sourcePath: String, completion: @escaping (Bool) -> Void = { _ in }) {
    guard !preview, !importingConfig, !fetching, playing == nil, let script else {
      completion(false)
      return
    }
    configProblem = nil
    importingConfig = true
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: ["import-config", sourcePath], environment: env)
      importingConfig = false
      let ok = (result.code == 0)
      if !ok {
        configProblem = Backend.reason(in: result.output) ?? "Config could not be imported."
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      completion(ok)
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
    panel.message = "Choose a Quake 4 folder, q4base folder, or pak001.pk4."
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
    if !openSteamApp() {
      openingSteam = false
      problem = "Steam was not found in Applications."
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
    guard depotSnapshot.coreReady, !using else { return }
    autoCloneTriggered = true
    watcher?.stop()
    watcher = nil
    var extra: [String] = []
    if !depotSnapshot.langReady { extra.append("--no-lang") }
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
    let w = Q4NativeDepotWatcher(rootURLs: depotCandidateURLs) { [weak self] snapshot in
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
    guard playing == nil, !fetching, !importingConfig, canPlaySelected else { return }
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
      if !ok && source != .folder {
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
    playing = nil
    problem = "\(Q4NativeArt.name) could not be started: \(String(cString: strerror(errno)))."
    start()
  }
}
