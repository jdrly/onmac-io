import AppKit
import Foundation
import SwiftUI

enum Q2NativeArt {
  static let gameID = "quake2-native"
  static let name = "Quake II"
  static let depotCommand = "download_depot 2320 2321"
  static let steamConsoleURL = URL(string: "steam://open/console")!
  static let getSteamURL = URL(string: "https://store.steampowered.com/about/")!
  static let steamBundleID = "com.valvesoftware.steam"
  static let pak0FullSize: Int64 = 183_997_730
  static let depotDownloadBytes: Int64 = 3_957_274_288
  static let extrasOrder = ["rogue", "xatrix", "ctf"]
  static let unofficial = "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake II is a trademark of id Software LLC."

  static func extraDisplayName(for id: String) -> String {
    switch id.lowercased() {
    case "xatrix": return "The Reckoning"
    case "rogue": return "Ground Zero"
    case "ctf": return "CTF"
    default: return id
    }
  }

  static func formatExtrasList(_ ids: [String]) -> String {
    let ordered = ["xatrix", "rogue", "ctf"].filter { ids.contains($0) }
    let names = (ordered.isEmpty ? ids : ordered).map(extraDisplayName(for:))
    switch names.count {
    case 0: return ""
    case 1: return names[0]
    case 2: return "\(names[0]) and \(names[1])"
    default: return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
    }
  }
}

struct Q2NativeByteProgress: Equatable, Sendable {
  let done: Int64
  let total: Int64
}

enum Q2NativePreset: String, CaseIterable, Sendable {
  case `default`, starter

  var name: String { rawValue.capitalized }
}

enum Q2NativeFrameCap: String, CaseIterable, Hashable, Sendable {
  case fps240 = "240"
  case fps125 = "125"
  case uncapped = "0"

  var label: String {
    switch self {
    case .fps240: return "240"
    case .fps125: return "125"
    case .uncapped: return "Uncapped"
    }
  }
}

struct Q2NativeDepotSnapshot: Equatable, Sendable {
  var depotExists = false
  var expectedPaks = 3
  var validPaks = 0
  var presentPaks = 0
  var requiredReady = false
  var hasInvalidPaks = false
  var totalBytes: Int64 = 0
  var hasTempFiles = false
  var stable = false
  var depotURL: URL? = nil
  var extrasComplete: [String] = []
  var extrasPending: [String] = []
  var extrasBytes: Int64 = 0
  var pak0Present: Bool? = nil
  var pak0Valid: Bool? = nil
  var pak1Present: Bool? = nil
  var pak1Valid: Bool? = nil
  var pak2Present: Bool? = nil
  var pak2Valid: Bool? = nil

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
    return min(max(Double(validPaks) / Double(target), 0.05), 0.96)
  }

  var hasExtrasActivity: Bool {
    !extrasComplete.isEmpty || !extrasPending.isEmpty
  }

  var extrasFraction: Double {
    let total = Q2NativeArt.extrasOrder.count
    guard total > 0, hasExtrasActivity else { return 0 }
    if extrasComplete.count >= total && extrasPending.isEmpty { return 1 }
    return min(max(Double(extrasComplete.count) / Double(total), 0.08), 0.96)
  }
}

private final class Q2NativeDepotWatcher: @unchecked Sendable {
  private struct CandidateState {
    var lastStamp: [(Int64, TimeInterval)]?
    var firstStableAt: Date?
  }

  private let depotURLs: [URL]
  private let expectedPak0Size: Int64
  private let stabilitySeconds: TimeInterval
  private let onUpdate: @MainActor @Sendable (Q2NativeDepotSnapshot) -> Void

  private var pollTimer: Timer?
  private var fsSources: [DispatchSourceFileSystemObject] = []
  private var watchedPaths: Set<String> = []
  private var candidateStates: [String: CandidateState] = [:]

  init(
    depotURLs: [URL],
    expectedPak0Size: Int64 = Q2NativeDepotWatcher.resolvedExpectedPak0Size(),
    stabilitySeconds: TimeInterval = 1.0,
    onUpdate: @escaping @MainActor @Sendable (Q2NativeDepotSnapshot) -> Void
  ) {
    self.depotURLs = depotURLs
    self.expectedPak0Size = expectedPak0Size
    self.stabilitySeconds = stabilitySeconds
    self.onUpdate = onUpdate
  }

  static func resolvedExpectedPak0Size() -> Int64 {
    if let raw = ProcessInfo.processInfo.environment["Q2M_PAK0_FULL"],
       let parsed = Int64(raw), parsed > 0 {
      return parsed
    }
    return Q2NativeArt.pak0FullSize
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
        depotURL.appendingPathComponent("baseq2"),
        depotURL.deletingLastPathComponent(),
        depotURL.deletingLastPathComponent().deletingLastPathComponent(),
      ]
      for extra in Q2NativeArt.extrasOrder {
        candidates.append(depotURL.appendingPathComponent(extra))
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
    var best = Q2NativeDepotSnapshot()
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

  private func isBetter(_ candidate: Q2NativeDepotSnapshot, than current: Q2NativeDepotSnapshot) -> Bool {
    if candidate.allReady != current.allReady { return candidate.allReady }
    if candidate.filesReady != current.filesReady { return candidate.filesReady }
    if candidate.validPaks != current.validPaks { return candidate.validPaks > current.validPaks }
    if candidate.totalBytes != current.totalBytes { return candidate.totalBytes > current.totalBytes }
    if candidate.depotExists != current.depotExists { return candidate.depotExists }
    return false
  }

  private func pollCandidate(_ depotURL: URL, now: Date) -> Q2NativeDepotSnapshot {
    let fm = FileManager.default
    let key = depotURL.path
    var state = candidateStates[key] ?? CandidateState()
    var snap = Q2NativeDepotSnapshot()
    var isDir: ObjCBool = false
    snap.depotExists = fm.fileExists(atPath: depotURL.path, isDirectory: &isDir) && isDir.boolValue

    guard snap.depotExists else {
      candidateStates.removeValue(forKey: key)
      return snap
    }

    snap.depotURL = depotURL
    let baseDir = locateSubdir(named: "baseq2", in: depotURL)
    let searchDirs = baseDir.map { [$0] } ?? []
    snap.hasTempFiles = containsTempFiles(in: depotURL) || (baseDir.map { containsTempFiles(in: $0) } ?? false)

    var stamps: [(Int64, TimeInterval)] = []
    var validCount = 0
    var presentCount = 0
    var invalidCount = 0
    var totalBytes: Int64 = 0

    for idx in 0..<3 {
      let fileName = "pak\(idx).pak"
      let present: Bool
      let valid: Bool
      if let pakURL = locateFile(named: fileName, in: searchDirs),
         let info = statInfo(pakURL) {
        present = true
        presentCount += 1
        totalBytes += info.size
        stamps.append((info.size, info.mtime))
        let requiredSize: Int64? = (idx == 0) ? expectedPak0Size : nil
        if Self.hasCompletePak(pakURL, fileSize: info.size, expectedSize: requiredSize) {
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
      let effectiveValid = snap.hasTempFiles ? false : valid
      switch idx {
      case 0:
        snap.pak0Present = present
        snap.pak0Valid = effectiveValid
      case 1:
        snap.pak1Present = present
        snap.pak1Valid = effectiveValid
      default:
        snap.pak2Present = present
        snap.pak2Valid = effectiveValid
      }
    }

    var completeExtras: [String] = []
    var pendingExtras: [String] = []
    var extrasBytes: Int64 = 0

    for extra in Q2NativeArt.extrasOrder {
      guard let extraDir = locateSubdir(named: extra, in: depotURL) else { continue }
      let extraHasTemp = containsTempFiles(in: extraDir)
      let pak0 = locateFile(named: "pak0.pak", in: [extraDir])
      let extraPaks = locateNumberedPaks(in: extraDir)
      var allValid = true
      for pakURL in extraPaks {
        if let info = statInfo(pakURL) {
          extrasBytes += info.size
          if !Self.hasCompletePak(pakURL, fileSize: info.size, expectedSize: nil) {
            allValid = false
          }
        } else {
          allValid = false
        }
      }
      if pak0 != nil && allValid && !extraHasTemp {
        completeExtras.append(extra)
      } else if !extraPaks.isEmpty || extraHasTemp {
        pendingExtras.append(extra)
      }
    }

    snap.presentPaks = presentCount
    snap.totalBytes = totalBytes
    snap.validPaks = snap.hasTempFiles ? 0 : validCount
    snap.hasInvalidPaks = invalidCount > 0
    snap.requiredReady = validCount == 3
    snap.extrasComplete = completeExtras
    snap.extrasPending = pendingExtras
    snap.extrasBytes = extrasBytes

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

  private func locateSubdir(named target: String, in root: URL) -> URL? {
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

  private func locateNumberedPaks(in dir: URL) -> [URL] {
    guard let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
      return []
    }
    return entries.filter { url in
      let low = url.lastPathComponent.lowercased()
      guard low.count == 8, low.hasPrefix("pak"), low.hasSuffix(".pak") else { return false }
      let digit = low[low.index(low.startIndex, offsetBy: 3)]
      return digit >= "0" && digit <= "9"
    }
  }

  private func containsTempFiles(in dir: URL) -> Bool {
    guard let entries = try? FileManager.default.contentsOfDirectory(
      at: dir,
      includingPropertiesForKeys: [.isRegularFileKey]
    ) else { return false }
    return entries.contains { url in
      guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
      let low = url.lastPathComponent.lowercased()
      return low.hasSuffix(".part") || low.hasSuffix(".tmp") || low.hasSuffix(".download") || low.hasSuffix(".downloading")
    }
  }

  private func statInfo(_ url: URL) -> (size: Int64, mtime: TimeInterval)? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? NSNumber,
          let date = attrs[.modificationDate] as? Date else { return nil }
    return (size.int64Value, date.timeIntervalSinceReferenceDate)
  }

  static func readUInt32LE(_ bytes: [UInt8], offset: Int) -> UInt32 {
    UInt32(bytes[offset])
      | (UInt32(bytes[offset + 1]) << 8)
      | (UInt32(bytes[offset + 2]) << 16)
      | (UInt32(bytes[offset + 3]) << 24)
  }

  static func hasCompletePak(_ url: URL, fileSize: Int64, expectedSize: Int64? = nil) -> Bool {
    guard fileSize >= 12 else { return false }
    if let expectedSize, fileSize != expectedSize { return false }
    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    guard let head = try? handle.read(upToCount: 12), head.count == 12 else { return false }
    let hb = [UInt8](head)
    guard hb[0] == 0x50, hb[1] == 0x41, hb[2] == 0x43, hb[3] == 0x4B else { return false }
    let dirofs = Int64(readUInt32LE(hb, offset: 4))
    let dirlen = Int64(readUInt32LE(hb, offset: 8))
    let limit: Int64 = 0x8000_0000
    guard dirofs >= 12, dirofs < limit, dirlen > 0, dirlen < limit, dirlen % 64 == 0,
          dirofs + dirlen <= fileSize else {
      return false
    }

    func validEntry(at offset: Int64) -> Bool {
      do {
        try handle.seek(toOffset: UInt64(offset))
        guard let raw = try handle.read(upToCount: 64), raw.count == 64 else { return false }
        let eb = [UInt8](raw)
        guard eb[0] != 0 else { return false }
        let fpos = Int64(readUInt32LE(eb, offset: 56))
        let flen = Int64(readUInt32LE(eb, offset: 60))
        return fpos < limit && flen < limit && fpos + flen <= dirofs
      } catch {
        return false
      }
    }

    guard validEntry(at: dirofs) else { return false }
    if dirlen > 64 {
      guard validEntry(at: dirofs + dirlen - 64) else { return false }
    }
    return true
  }
}

@MainActor
final class Q2NativeOnboardingModel: ObservableObject {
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
  @Published var depotSnapshot: Q2NativeDepotSnapshot
  @Published var copiedFeedback = false
  @Published var openingSteam = false
  @Published var playing: Source?
  @Published var problem: String?
  @Published var metalHUD: Bool
  @Published var frameCap: Q2NativeFrameCap
  @Published var skipLauncher: Bool
  @Published var debugLogging: Bool
  @Published private(set) var collectingLogs = false
  @Published var prefsProblem: String?
  @Published var configProblem: String?
  @Published private(set) var importingConfig = false
  @Published private(set) var applyingPreset: Q2NativePreset?
  @Published private(set) var importingExtras = false
  @Published private(set) var removingDepot = false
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
    if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Q2NativeArt.steamBundleID) {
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
      app.bundleIdentifier == Q2NativeArt.steamBundleID ||
        app.executableURL?.lastPathComponent == "steam_osx"
    }
    if running { return .running }
    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: Q2NativeArt.steamBundleID) != nil ||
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
    Q2NativeOnboardingModel.currentScreenLimit()
  }
  var presentCollectLogsResult: @MainActor (String?, String?) -> Void = { zip, problem in
    Q2NativeOnboardingModel.showCollectLogsAlert(zip: zip, problem: problem)
  }
  var confirmRemoveDepot: @MainActor () -> Bool = {
    Q2NativeOnboardingModel.showRemoveDepotAlert(bytes: Q2NativeArt.depotDownloadBytes)
  }

  private static let steamNotInstalledProblem = "Steam is not installed on this Mac. Install Steam first, then open Steam's console."

  private let script: URL?
  private let preview: Bool
  private var timer: Timer?
  private var copyResetTask: Task<Void, Never>?
  private var workspaceObservers: [NSObjectProtocol] = []
  private var watcher: Q2NativeDepotWatcher?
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
    depotSnapshot = Q2NativeDepotSnapshot()
    metalHUD = false
    frameCap = .fps240
    skipLauncher = false
    debugLogging = false
    self.confirmRemoveDepot = { [weak self] in
      let total = self?.depotTotalBytes ?? Q2NativeArt.depotDownloadBytes
      return Self.showRemoveDepotAlert(bytes: total)
    }
  }

  init(
    status: [String: String],
    choice: Source? = nil,
    phase: Phase = .choices,
    steamApp: SteamAppState = .running,
    depotSnapshot: Q2NativeDepotSnapshot = Q2NativeDepotSnapshot(),
    copiedFeedback: Bool = false,
    openingSteam: Bool = false,
    using: Bool = false,
    autoCloned: Bool = false,
    importingConfig: Bool = false,
    importingExtras: Bool = false,
    removingDepot: Bool = false,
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
    self.importingConfig = importingConfig
    self.importingExtras = importingExtras
    self.removingDepot = removingDepot
    self.collectingLogs = collectingLogs
    self.problem = problem
    self.configProblem = configProblem
    self.prefsProblem = prefsProblem
    self.openedOn = openedOn
    self.metalHUD = status["pref_metal_hud"] == "1"
    self.frameCap = Q2NativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .fps240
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
      .appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2320/depot_2321")
  }

  private static var defaultSteamLegacyDepotURL: URL {
    URL(fileURLWithPath: homeDirectoryPath)
      .appendingPathComponent("Library/Application Support/Steam/steamapps/content/app_2320/depot_2321")
  }

  var depotCandidateURLs: [URL] {
    if let env = ProcessInfo.processInfo.environment["Q2M_STEAM_DEPOT"], !env.isEmpty {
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

  var isDepotGuide: Bool {
    phase == .depotGuide
  }

  var depotState: String { status["depot"] ?? "absent" }
  var depotPaks: Int { Int(status["depot_paks"] ?? "") ?? 0 }
  var depotFound: Bool {
    depotState == "found" || status["depot_copied"] == "1" || (phase == .depotGuide && depotSnapshot.allReady)
  }
  var depotRemovable: Bool { status["depot_removable"] == "1" }
  var depotTotalBytes: Int64 {
    if let parsed = Int64(status["depot_total"] ?? ""), parsed > 0 {
      return parsed
    }
    return Q2NativeArt.depotDownloadBytes
  }

  var steamInstallFound: Bool { status["steam"] == "found" || status["steam_copied"] == "1" }
  var steamInstallDir: String { status["steam_dir"] ?? "" }

  var freeState: String { status["free"] ?? "absent" }
  var freeMessage: String { status["free_message"] ?? "" }
  var freeProgress: Q2NativeByteProgress? {
    guard freeState == "downloading" || busyState == "use-free" || (using && playing == .free) else { return nil }
    let done = Int64(status["free_bytes"] ?? "") ?? 0
    guard let total = Int64(status["free_total"] ?? ""), total > 0 else { return nil }
    return Q2NativeByteProgress(done: min(done, total), total: total)
  }

  private static func parseIDList(_ raw: String?) -> [String] {
    guard let raw, !raw.isEmpty else { return [] }
    return raw.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
  }

  var installedExtras: [String] { Self.parseIDList(status["extras"]) }
  var depotExtrasComplete: [String] {
    let fromStatus = Self.parseIDList(status["depot_extras"])
    if !fromStatus.isEmpty { return fromStatus }
    return phase == .depotGuide ? depotSnapshot.extrasComplete : []
  }
  var depotExtrasPending: [String] {
    let fromStatus = Self.parseIDList(status["depot_extras_pending"])
    if !fromStatus.isEmpty { return fromStatus }
    return phase == .depotGuide ? depotSnapshot.extrasPending : []
  }
  var folderExtras: [String] { Self.parseIDList(folderLines["folder_extras"]) }

  var availableExtrasToImport: [String] {
    let installed = Set(installedExtras)
    var seen: Set<String> = []
    var out: [String] = []
    for id in depotExtrasComplete {
      if !installed.contains(id) && seen.insert(id).inserted {
        out.append(id)
      }
    }
    return out
  }

  var pendingExtrasToDownload: [String] {
    let installed = Set(installedExtras)
    let available = Set(availableExtrasToImport)
    return depotExtrasPending.filter { !installed.contains($0) && !available.contains($0) }
  }

  var showExpansionsRow: Bool {
    guard readyOn != nil else { return false }
    return !availableExtrasToImport.isEmpty || !pendingExtrasToDownload.isEmpty || !installedExtras.isEmpty
  }

  private var folderLines: [String: String] { looked ?? status }
  var folder: String? { folderLines["folder"].flatMap { $0.isEmpty ? nil : $0 } }
  var folderState: String { folderLines["folder_state"] ?? "none" }
  var folderMessage: String { folderLines["folder_message"] ?? "" }

  var readyOn: Source? { status["ready"] == "1" ? Source(rawValue: status["source"] ?? "") : nil }
  var inUse: Source? { openedOn != nil && openedOn == readyOn ? openedOn : nil }
  var busyState: String { status["busy"] ?? "" }
  var isDownloadingFree: Bool {
    freeState == "downloading" || busyState == "use-free" || (using && playing == .free)
  }
  var fetching: Bool { using || importingExtras || removingDepot || !busyState.isEmpty }

  var isConfigBusy: Bool { importingConfig || applyingPreset != nil }
  var canApplyDefaults: Bool {
    loaded && !isConfigBusy && !fetching && playing == nil
  }

  var importProgress: Q2NativeByteProgress? {
    guard let done = Int64(status["import_bytes"] ?? ""),
          let total = Int64(status["import_total"] ?? ""), total > 0 else { return nil }
    return Q2NativeByteProgress(done: min(done, total), total: total)
  }

  var playsAtOnce: Bool { readyOn == choice && !(choice == .folder && looked != nil) }

  var canPlaySelected: Bool {
    switch choice {
    case .depot: return depotFound
    case .steam: return steamInstallFound
    case .folder: return folderState == "ok"
    case .free: return freeState == "ready"
    }
  }

  private func nonEmpty(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
  }

  var inUsePath: String? { nonEmpty(status["in_use_path"]) }
  var inUseLabel: String? { nonEmpty(status["in_use_label"]) }
  var depotDir: String? { nonEmpty(status["depot_dir"]) }
  var homeDir: String? { nonEmpty(status["home_dir"]) }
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
    if let label = nonEmpty(status["steam_label"]) { return label }
    if let range = steamInstallDir.range(of: "/CrossOver/Bottles/") {
      let rest = steamInstallDir[range.upperBound...]
      let name = rest.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
      return name.isEmpty ? "CrossOver" : "CrossOver (\(name))"
    }
    if steamInstallDir.contains("CrossOver") { return "CrossOver" }
    return "Steam (Quakes on Mac bottle)"
  }

  var activePreset: Q2NativePreset? {
    guard homeConfigPresent else { return nil }
    return Q2NativePreset(rawValue: status["pref_config_preset"] ?? "")
  }
  var configNotice: String? { activePreset.map { "\($0.name) applied" } }
  var homeConfigPresent: Bool { status["home_config_present"] == "yes" }
  var homeConfigDir: String? { nonEmpty(status["home_config_dir"]) }
  var detectedConfigDir: String? { nonEmpty(status["detected_config_dir"]) }
  var detectedConfigLabel: String? { nonEmpty(status["detected_config_label"]) }
  var detectedConfigCount: Int { Int(status["detected_config_count"] ?? "") ?? 0 }
  var importedConfigFrom: String? { nonEmpty(status["imported_config_from"]) }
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
        frameCap = Q2NativeFrameCap(rawValue: rawFPS) ?? .fps240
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
      } else if values["steam"] == "found" || values["steam_copied"] == "1" {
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

  func setFrameCap(_ cap: Q2NativeFrameCap) {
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

  static func formatGigabytes(_ bytes: Int64) -> String {
    let gb = Double(max(bytes, 0)) / 1_000_000_000.0
    let text = gb.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))
    return "\(text) GB"
  }

  static func showRemoveDepotAlert(bytes: Int64) -> Bool {
    let alert = NSAlert()
    alert.messageText = "Remove Steam's download?"
    alert.informativeText = "Moves Steam's Quake II download (\(formatGigabytes(bytes))) to the Trash. Quake II Native keeps its own copy."
    alert.addButton(withTitle: "Move to Trash")
    alert.addButton(withTitle: "Cancel")
    NSApp?.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertFirstButtonReturn
  }

  static func showCollectLogsAlert(zip: String?, problem: String?) {
    let alert = NSAlert()
    if let zip {
      let folder = FileManager.default.displayName(atPath: (zip as NSString).deletingLastPathComponent)
      alert.messageText = "Logs collected"
      alert.informativeText = "Saved \((zip as NSString).lastPathComponent) to \(folder). Attach it to a GitHub issue for troubleshooting.\n\nPersonal paths, names, IP addresses, Steam IDs, and server secrets are redacted."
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
      env["Q2M_SCREEN_LIMIT"] = limit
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

  func openGameFolder() {
    guard !preview else { return }
    guard let dir = homeDir else {
      problem = "Game folder is not available yet."
      return
    }
    problem = nil
    if !revealFolder(URL(fileURLWithPath: dir)) {
      problem = "Game folder could not be opened."
    }
  }

  func importDetectedConfig(completion: (@MainActor (Bool) -> Void)? = nil) {
    guard let sourceDir = detectedConfigDir else {
      completion?(false)
      return
    }
    importConfig(from: sourceDir, completion: completion)
  }

  func chooseConfigFolder() {
    guard !preview, !isConfigBusy, !fetching, playing == nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a Quake II config folder or .cfg file."
    panel.prompt = "Import"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    importConfig(from: url.path)
  }

  private func importConfig(from sourceDir: String, completion: (@MainActor (Bool) -> Void)? = nil) {
    guard !preview, !isConfigBusy, !fetching, playing == nil, let script else {
      completion?(false)
      return
    }
    configProblem = nil
    importingConfig = true
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: ["import-config", sourceDir], environment: env)
      importingConfig = false
      let ok = (result.code == 0)
      if !ok {
        configProblem = Backend.reason(in: result.output) ?? "Config could not be imported."
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      completion?(ok)
    }
  }

  func applyDefaults(_ preset: Q2NativePreset, completion: (@MainActor (Bool) -> Void)? = nil) {
    guard !preview, canApplyDefaults, let script else {
      completion?(false)
      return
    }
    configProblem = nil
    applyingPreset = preset
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: ["apply-defaults", preset.rawValue], environment: env)
      let ok = (result.code == 0)
      if !ok {
        configProblem = Backend.reason(in: result.output) ?? "\(preset.name) settings could not be applied."
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      applyingPreset = nil
      completion?(ok)
    }
  }

  func importExtras(depotOverride: URL? = nil, completion: (@MainActor (Bool) -> Void)? = nil) {
    guard !preview, !fetching, !isConfigBusy, playing == nil, let script else {
      completion?(false)
      return
    }
    problem = nil
    importingExtras = true
    var env = ProcessInfo.processInfo.environment
    if let depotOverride {
      env["Q2M_STEAM_DEPOT"] = depotOverride.path
    }
    Task {
      let result = await Backend.run(script: script, arguments: ["import", "extras"], environment: env)
      importingExtras = false
      let ok = (result.code == 0)
      if !ok {
        problem = Backend.reason(in: result.output) ?? "Expansion files could not be imported."
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      completion?(ok)
    }
  }

  func removeDepotDownload(completion: (@MainActor (Bool) -> Void)? = nil) {
    guard !preview, !fetching, !isConfigBusy, playing == nil, depotRemovable, let script else {
      completion?(false)
      return
    }
    guard confirmRemoveDepot() else {
      completion?(false)
      return
    }
    problem = nil
    removingDepot = true
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: ["remove-depot-download"], environment: env)
      removingDepot = false
      let ok = (result.code == 0)
      if !ok {
        problem = Backend.reason(in: result.output) ?? "Steam's download could not be moved to the Trash."
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      completion?(ok)
    }
  }

  func startFreeDemo() {
    guard playing == nil, !fetching, !isConfigBusy else { return }
    choice = .free
    problem = nil
    if playsAtOnce {
      becomeTheGame()
      return
    }
    playing = .free
    runImport(.free) { [weak self] _ in
      guard let self else { return }
      self.verdictFrom = self.asked + 1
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
    panel.message = "Choose a Quake II folder, baseq2, or pak0.pak."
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
      } else if !openURL(Q2NativeArt.steamConsoleURL) {
        problem = "Steam could not be opened. Install Steam from store.steampowered.com first."
      }
      startDepotWatcher()
    }
  }

  func openGetSteam() {
    guard !preview else { return }
    problem = nil
    if !openURL(Q2NativeArt.getSteamURL) {
      problem = "Could not open store.steampowered.com."
    }
  }

  func copyDepotCommand() {
    if !preview {
      copyToClipboard(Q2NativeArt.depotCommand)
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
    if !openURL(Q2NativeArt.steamConsoleURL) {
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

  func retryDepotImport() {
    guard !preview, phase == .depotGuide, depotSnapshot.allReady, !using, !fetching else { return }
    autoCloneTriggered = true
    watcher?.stop()
    watcher = nil
    runImport(.depot, depotOverride: depotSnapshot.depotURL) { [weak self] ok in
      guard let self else { return }
      if ok {
        self.depotSnapshot = Q2NativeDepotSnapshot()
        self.openedOn = .depot
        self.autoCloned = true
        self.phase = .choices
        self.activateWindow()
      } else {
        self.autoCloneTriggered = false
      }
    }
  }

  func cancelDepotGuide() {
    watcher?.stop()
    watcher = nil
    depotSnapshot = Q2NativeDepotSnapshot()
    autoCloneTriggered = false
    phase = .choices
    problem = nil
    if !preview {
      activateWindow()
    }
  }

  private func startDepotWatcher() {
    watcher?.stop()
    watcher = nil

    let primary = Q2NativeDepotWatcher(depotURLs: depotCandidateURLs) { [weak self] snapshot in
      guard let self, self.watcher != nil else { return }
      self.depotSnapshot = snapshot
      if snapshot.allReady && !self.autoCloneTriggered && !self.using {
        self.autoCloneTriggered = true
        self.watcher?.stop()
        self.watcher = nil
        self.runImport(.depot, depotOverride: snapshot.depotURL) { [weak self] ok in
          guard let self else { return }
          if ok {
            self.depotSnapshot = Q2NativeDepotSnapshot()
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
    watcher = primary
    primary.start()
  }

  func play() {
    guard playing == nil, !fetching, !isConfigBusy else { return }
    if choice == .free && !canPlaySelected {
      startFreeDemo()
      return
    }
    guard canPlaySelected else { return }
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
      env["Q2M_STEAM_DEPOT"] = depotOverride.path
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
    frameCap: Q2NativeFrameCap,
    debugLogging: Bool
  ) -> String {
    var parts = ["+set", "r_maxfps", frameCap.rawValue]
    if debugLogging {
      parts += ["+set", "developer", "1"]
    }
    return parts.joined(separator: " ")
  }

  static func applyLaunchEnvironment(
    metalHUD: Bool,
    frameCap: Q2NativeFrameCap,
    debugLogging: Bool = false,
    environment: [String: String]? = nil
  ) {
    if metalHUD {
      setenv("MTL_HUD_ENABLED", "1", 1)
    } else {
      unsetenv("MTL_HUD_ENABLED")
    }
    setenv("Q2M_FPS", frameCap.rawValue, 1)
    setenv("Q2M_FPS_IN_ARGS", "1", 1)
    let launchArgs = launchArguments(frameCap: frameCap, debugLogging: debugLogging)
    setenv("Q2M_LAUNCH_ARGS", launchArgs, 1)
    let env = environment ?? ProcessInfo.processInfo.environment
    let logsDir: String
    if let q2m = env["Q2M_LOGS"], !q2m.isEmpty {
      logsDir = q2m
    } else if let qom = env["QOM_LOGS"], !qom.isEmpty {
      logsDir = qom
    } else if let logs = env["QL_LOGS"], !logs.isEmpty {
      logsDir = logs
    } else {
      logsDir = URL(fileURLWithPath: Self.homeDirectoryPath)
        .appendingPathComponent("Library/Logs/Quakes on Mac").path
    }
    try? FileManager.default.createDirectory(atPath: logsDir, withIntermediateDirectories: true)
    rotateLogFile(atPath: (logsDir as NSString).appendingPathComponent("q2-metal.log"))
    if debugLogging {
      let flipTrace = (logsDir as NSString).appendingPathComponent("q2-flip-trace.log")
      rotateLogFile(atPath: flipTrace)
      setenv("Q2M_STATS", "250", 1)
      setenv("Q2M_FLIP_TRACE", flipTrace, 1)
    } else {
      unsetenv("Q2M_STATS")
      unsetenv("Q2M_FLIP_TRACE")
    }
  }

  private func becomeTheGame() {
    guard !preview else { return }
    if applauncher_is_window() == 0 {
      playing = nil
      problem = "This window was opened by itself, not by \(Q2NativeArt.name): there is no game to start from here."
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
    problem = "\(Q2NativeArt.name) could not be started: \(String(cString: strerror(errno)))."
    start()
  }
}
