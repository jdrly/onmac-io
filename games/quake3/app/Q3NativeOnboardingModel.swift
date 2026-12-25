import AppKit
import Foundation
import SwiftUI

enum Q3NativeArt {
  static let gameID = "quake3"
  static let name = "Quake III Arena"
  static let depotCommand = "download_depot 2200 2201"
  static let teamArenaDepotCommand = "download_depot 2350 2351"
  static let steamConsoleURL = URL(string: "steam://open/console")!
  static let getSteamURL = URL(string: "https://store.steampowered.com/about/")!
  static let steamBundleID = "com.valvesoftware.steam"
}

@MainActor
enum Q3NativeBundleMetadata {
  static let profile = LauncherProfile.q3

  static let licenseSpecs: [LauncherLicenseSpec] = [
    LauncherLicenseSpec(
      id: "gpl2",
      title: "Quake III Arena and Quake3e",
      subtitle: "GNU General Public License v2",
      versionLine: "Version 2, June 1991",
      filenames: ["Quake3e-GPL-2.0.txt"]
    ),
    LauncherLicenseSpec(
      id: "lgpl21",
      title: "applauncher",
      subtitle: "GNU Lesser General Public License v2.1",
      versionLine: "Version 2.1, February 1999",
      filenames: ["applauncher-LGPL-2.1.txt"]
    ),
    LauncherLicenseSpec(
      id: "kit",
      title: "Launcher Kit",
      subtitle: "MIT License",
      filenames: ["launcher-kit-MIT.txt"]
    ),
    LauncherLicenseSpec(
      id: "sparkle",
      title: "Sparkle",
      subtitle: "Updater notices",
      filenames: ["Sparkle-LICENSE.txt"]
    ),
    LauncherLicenseSpec(
      id: "barlow",
      title: "Barlow Condensed",
      subtitle: "SIL Open Font License 1.1",
      filenames: ["BarlowCondensed-OFL.txt"]
    ),
    LauncherLicenseSpec(
      id: "sdl3",
      title: "SDL3",
      subtitle: "zlib License",
      filenames: ["SDL3-zlib.txt"]
    ),
  ]

  static let legalModel: LauncherLegalModel = LauncherLegalModel(
    sectionTitle: "Quake III Arena on Mac",
    notices: LauncherLicenseLoader.loadNotices(specs: licenseSpecs)
  )

  static let engineVersion: String = {
    let candidates = [
      Bundle.main.resourceURL?.appendingPathComponent("VERSION"),
      Kit.resources.appendingPathComponent("VERSION"),
    ].compactMap { $0 }
    for url in candidates {
      if let raw = try? String(contentsOf: url, encoding: .utf8),
         let firstLine = raw.split(separator: "\n").first {
        let token = firstLine.split(separator: ",").first?
          .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if token.lowercased().hasPrefix("quake3e ") {
          let version = token.dropFirst("quake3e ".count).split(separator: " ").first.map(String.init) ?? ""
          if !version.isEmpty {
            return "Quake3e \(version)"
          }
        }
      }
    }
    return "Quake3e"
  }()

  static var installedAppVersion: String? {
    let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
  }
}

struct Q3NativeByteProgress: Equatable, Sendable {
  let done: Int64
  let total: Int64
}

struct Q3NativeMod: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let name: String

  static let baseq3 = Q3NativeMod(id: "baseq3", name: "Quake III Arena")

  static func isValidID(_ id: String) -> Bool {
    guard !id.isEmpty, !id.contains(".."), !id.contains("/") else { return false }
    let scalars = Array(id.unicodeScalars)
    guard let first = scalars.first, isASCIIAlnum(first) else { return false }
    for scalar in scalars.dropFirst() {
      if !(isASCIIAlnum(scalar) || scalar == "." || scalar == "_" || scalar == "-") {
        return false
      }
    }
    return true
  }

  private static func isASCIIAlnum(_ scalar: UnicodeScalar) -> Bool {
    let v = scalar.value
    return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
  }

  static func displayName(for id: String) -> String {
    switch id.lowercased() {
    case "baseq3": return "Quake III Arena"
    case "missionpack": return "Team Arena"
    case "cpma": return "CPMA"
    case "osp": return "OSP"
    case "defrag": return "DeFRaG"
    case "threewave": return "Threewave CTF"
    case "excessiveplus": return "Excessive Plus"
    case "freeze": return "FreezeTag"
    default:
      let words = id.replacingOccurrences(of: "_", with: " ")
        .replacingOccurrences(of: "-", with: " ")
        .split(separator: " ")
        .map { part -> String in
          guard let first = part.first else { return "" }
          return first.uppercased() + part.dropFirst()
        }
      let joined = words.joined(separator: " ")
      return joined.isEmpty ? id : joined
    }
  }

  static func parseList(_ raw: String?) -> [Q3NativeMod] {
    guard let raw, !raw.isEmpty else { return [.baseq3] }
    var seen: Set<String> = []
    var result: [Q3NativeMod] = []
    for entry in raw.split(separator: "|") {
      guard let colon = entry.firstIndex(of: ":") else { continue }
      let id = String(entry[entry.startIndex..<colon])
      let name = String(entry[entry.index(after: colon)...])
      guard isValidID(id) else { continue }
      let lower = id.lowercased()
      guard seen.insert(lower).inserted else { continue }
      result.append(Q3NativeMod(id: id, name: name.isEmpty ? displayName(for: id) : name))
    }
    if result.isEmpty { return [.baseq3] }
    if !seen.contains("baseq3") {
      result.insert(.baseq3, at: 0)
    }
    return result
  }
}

struct Q3NativeCatalogMod: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let name: String
  let sizeLabel: String
  let installed: Bool

  static let defaults: [Q3NativeCatalogMod] = [
    Q3NativeCatalogMod(id: "cpma", name: "CPMA 1.53", sizeLabel: "16.9 MB", installed: false),
    Q3NativeCatalogMod(id: "cpma-mappack", name: "CPMA Mappack", sizeLabel: "122.5 MB", installed: false),
    Q3NativeCatalogMod(id: "osp", name: "OSP 1.03a", sizeLabel: "55.9 MB", installed: false),
    Q3NativeCatalogMod(id: "defrag", name: "DeFRaG 1.91.27", sizeLabel: "4.0 MB", installed: false),
  ]

  var menuTitle: String {
    if installed {
      return "\(name) (\(sizeLabel), Installed)"
    }
    return "\(name) (\(sizeLabel))"
  }

  static func parseCatalog(_ raw: String?) -> [Q3NativeCatalogMod] {
    guard let raw, !raw.isEmpty else { return defaults }
    var seen: Set<String> = []
    var result: [Q3NativeCatalogMod] = []
    for entry in raw.split(separator: "|") {
      let parts = entry.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
      guard parts.count == 4 else { continue }
      let id = String(parts[0])
      let name = String(parts[1])
      let sizeLabel = String(parts[2])
      let installed = parts[3] == "1"
      guard Q3NativeMod.isValidID(id), !name.isEmpty, seen.insert(id).inserted else { continue }
      result.append(Q3NativeCatalogMod(id: id, name: name, sizeLabel: sizeLabel, installed: installed))
    }
    return result.isEmpty ? defaults : result
  }
}

enum Q3NativeFrameCap: String, CaseIterable, Hashable, Sendable {
  case fps125 = "125"
  case uncapped = "0"

  var label: String {
    switch self {
    case .fps125: return "125 (classic)"
    case .uncapped: return "Uncapped"
    }
  }
}

enum Q3NativeDepotKind: Equatable, Sendable {
  case baseq3
  case missionpack

  var expectedPaks: Int {
    switch self {
    case .baseq3: return 9
    case .missionpack: return 1
    }
  }

  var scanPaks: Int {
    switch self {
    case .baseq3: return 9
    case .missionpack: return 4
    }
  }

  var subdir: String {
    switch self {
    case .baseq3: return "baseq3"
    case .missionpack: return "missionpack"
    }
  }

  var command: String {
    switch self {
    case .baseq3: return Q3NativeArt.depotCommand
    case .missionpack: return Q3NativeArt.teamArenaDepotCommand
    }
  }

  var fileSummary: String {
    switch self {
    case .baseq3: return "baseq3/pak0.pk3..pak8.pk3"
    case .missionpack: return "missionpack/pak0.pk3"
    }
  }
}

struct Q3NativeDepotSnapshot: Equatable, Sendable {
  var depotExists = false
  var expectedPaks = 9
  var validPaks = 0
  var presentPaks = 0
  var requiredReady = false
  var hasInvalidPaks = false
  var totalBytes: Int64 = 0
  var hasTempFiles = false
  var modified: [TimeInterval] = []
  var stable = false
  var depotURL: URL? = nil

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.depotExists == rhs.depotExists &&
      lhs.expectedPaks == rhs.expectedPaks &&
      lhs.validPaks == rhs.validPaks &&
      lhs.presentPaks == rhs.presentPaks &&
      lhs.requiredReady == rhs.requiredReady &&
      lhs.hasInvalidPaks == rhs.hasInvalidPaks &&
      lhs.totalBytes == rhs.totalBytes &&
      lhs.hasTempFiles == rhs.hasTempFiles &&
      lhs.modified == rhs.modified &&
      lhs.stable == rhs.stable &&
      lhs.depotURL?.standardizedFileURL.path == rhs.depotURL?.standardizedFileURL.path
  }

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
}

private final class Q3NativeDepotWatcher: @unchecked Sendable {
  private struct CandidateState {
    var lastStamp: [(Int64, TimeInterval)]?
    var firstStableAt: Date?
  }

  private let kind: Q3NativeDepotKind
  private let depotURLs: [URL]
  private let stabilitySeconds: TimeInterval
  private let onUpdate: @MainActor @Sendable (Q3NativeDepotSnapshot) -> Void

  private var pollTimer: Timer?
  private var fsSources: [DispatchSourceFileSystemObject] = []
  private var watchedPaths: Set<String> = []
  private var candidateStates: [String: CandidateState] = [:]

  init(
    kind: Q3NativeDepotKind,
    depotURLs: [URL],
    stabilitySeconds: TimeInterval = LauncherWatchTiming.current.stability,
    onUpdate: @escaping @MainActor @Sendable (Q3NativeDepotSnapshot) -> Void
  ) {
    self.kind = kind
    self.depotURLs = depotURLs
    self.stabilitySeconds = stabilitySeconds
    self.onUpdate = onUpdate
  }

  func start() {
    stop()
    armFileSystemWatches()
    poll()
    pollTimer = Timer.scheduledTimer(withTimeInterval: LauncherWatchTiming.current.poll, repeats: true) { [weak self] _ in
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
        depotURL.appendingPathComponent(kind.subdir),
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
    var best = Q3NativeDepotSnapshot(expectedPaks: kind.expectedPaks)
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

  private func isBetter(_ candidate: Q3NativeDepotSnapshot, than current: Q3NativeDepotSnapshot) -> Bool {
    if candidate.allReady != current.allReady { return candidate.allReady }
    if candidate.filesReady != current.filesReady { return candidate.filesReady }
    if candidate.validPaks != current.validPaks { return candidate.validPaks > current.validPaks }
    if candidate.totalBytes != current.totalBytes { return candidate.totalBytes > current.totalBytes }
    if candidate.depotExists != current.depotExists { return candidate.depotExists }
    return false
  }

  private func pollCandidate(_ depotURL: URL, now: Date) -> Q3NativeDepotSnapshot {
    let fm = FileManager.default
    let key = depotURL.path
    var state = candidateStates[key] ?? CandidateState()
    var snap = Q3NativeDepotSnapshot(expectedPaks: kind.expectedPaks)
    var isDir: ObjCBool = false
    snap.depotExists = fm.fileExists(atPath: depotURL.path, isDirectory: &isDir) && isDir.boolValue

    guard snap.depotExists else {
      candidateStates.removeValue(forKey: key)
      return snap
    }

    snap.depotURL = depotURL
    let subDir = locateSubdir(named: kind.subdir, in: depotURL)
    var searchDirs = subDir.map { [$0, depotURL] } ?? [depotURL]
    snap.hasTempFiles = containsTempFiles(in: depotURL) || (subDir.map { containsTempFiles(in: $0) } ?? false)

    var stamps: [(Int64, TimeInterval)] = []
    var validCount = 0
    var presentCount = 0
    var requiredValidCount = 0
    var invalidCount = 0
    var totalBytes: Int64 = 0

    for idx in 0..<kind.scanPaks {
      let fileName = "pak\(idx).pk3"
      if let pakURL = locateFile(named: fileName, in: searchDirs),
         let info = statInfo(pakURL) {
        if kind == .missionpack && idx == 0 {
          searchDirs = [pakURL.deletingLastPathComponent()]
        }
        presentCount += 1
        totalBytes += info.size
        stamps.append((info.size, info.mtime))
        if hasCompleteZip(pakURL, fileSize: info.size) {
          validCount += 1
          if idx < kind.expectedPaks {
            requiredValidCount += 1
          }
        } else {
          invalidCount += 1
        }
      } else {
        stamps.append((-1, -1))
      }
    }

    snap.modified = stamps.map { $0.1 }
    snap.presentPaks = presentCount
    snap.totalBytes = totalBytes
    snap.validPaks = snap.hasTempFiles ? 0 : validCount
    snap.hasInvalidPaks = invalidCount > 0
    snap.requiredReady = requiredValidCount == kind.expectedPaks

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

  private func containsTempFiles(in dir: URL) -> Bool {
    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return false }
    return entries.contains { name in
      let low = name.lowercased()
      return low.hasSuffix(".part") || low.hasSuffix(".tmp") || low.hasSuffix(".download") || low.hasSuffix(".downloading")
    }
  }

  private func statInfo(_ url: URL) -> (size: Int64, mtime: TimeInterval)? {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? NSNumber,
          let date = attrs[.modificationDate] as? Date else { return nil }
    return (size.int64Value, date.timeIntervalSinceReferenceDate)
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

@MainActor
final class Q3NativeOnboardingModel: ObservableObject {
  enum Source: String, Sendable {
    case depot, steam, folder
  }

  enum SteamAppState: String, Equatable, Sendable {
    case running, stopped, absent
  }

  enum Phase: Equatable, Sendable {
    case choices
    case depotGuide(Q3NativeDepotKind)
  }

  @Published var status: [String: String]
  @Published var loaded: Bool
  @Published var choice: Source
  @Published var phase: Phase
  @Published var steamApp: SteamAppState
  @Published var depotSnapshot: Q3NativeDepotSnapshot
  @Published var taDepotSnapshot: Q3NativeDepotSnapshot
  @Published var copiedFeedback = false
  @Published var openingSteam = false
  @Published var playing: Source?
  @Published var problem: String?
  @Published var metalHUD: Bool
  @Published var frameCap: Q3NativeFrameCap
  @Published var skipLauncher: Bool
  @Published var debugLogging: Bool
  @Published var selectedMod: String
  @Published var mods: [Q3NativeMod]
  @Published var modCatalog: [Q3NativeCatalogMod]
  @Published var selectedCatalogModID: String
  @Published private(set) var installingModID: String?
  @Published private(set) var collectingLogs = false
  @Published var prefsProblem: String?
  @Published var configProblem: String?
  @Published var configNotice: String?
  @Published var modsProblem: String?
  @Published private(set) var importingConfig = false
  @Published private(set) var applyingDefaults = false
  @Published private(set) var syncingConfig = false
  @Published private(set) var importingTeamArena = false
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
    if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Q3NativeArt.steamBundleID) {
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
      app.bundleIdentifier == Q3NativeArt.steamBundleID ||
        app.executableURL?.lastPathComponent == "steam_osx"
    }
    if running { return .running }
    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: Q3NativeArt.steamBundleID) != nil ||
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
    Q3NativeOnboardingModel.currentScreenLimit()
  }
  var presentCollectLogsResult: @MainActor (String?, String?) -> Void = { zip, problem in
    Q3NativeOnboardingModel.showCollectLogsAlert(zip: zip, problem: problem)
  }

  private static let steamNotInstalledProblem = "Steam is not installed on this Mac. Install Steam first, then open Steam's console."

  private let script: URL?
  private let preview: Bool
  private var timer: Timer?
  private var copyResetTask: Task<Void, Never>?
  private var workspaceObservers: [NSObjectProtocol] = []
  private var watcher: Q3NativeDepotWatcher?
  private var taWatcher: Q3NativeDepotWatcher?
  private var watcherToken = 0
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
    depotSnapshot = Q3NativeDepotSnapshot(expectedPaks: 9)
    taDepotSnapshot = Q3NativeDepotSnapshot(expectedPaks: 1)
    metalHUD = false
    frameCap = .fps125
    skipLauncher = false
    debugLogging = false
    selectedMod = "baseq3"
    mods = [.baseq3]
    modCatalog = Q3NativeCatalogMod.defaults
    selectedCatalogModID = Q3NativeCatalogMod.defaults[0].id
    installingModID = nil
  }

  init(
    status: [String: String],
    choice: Source? = nil,
    phase: Phase = .choices,
    steamApp: SteamAppState = .running,
    depotSnapshot: Q3NativeDepotSnapshot = Q3NativeDepotSnapshot(expectedPaks: 9),
    taDepotSnapshot: Q3NativeDepotSnapshot = Q3NativeDepotSnapshot(expectedPaks: 1),
    copiedFeedback: Bool = false,
    openingSteam: Bool = false,
    using: Bool = false,
    autoCloned: Bool = false,
    importingConfig: Bool = false,
    applyingDefaults: Bool = false,
    syncingConfig: Bool = false,
    importingTeamArena: Bool = false,
    collectingLogs: Bool = false,
    installingModID: String? = nil,
    selectedCatalogModID: String? = nil,
    problem: String? = nil,
    configProblem: String? = nil,
    configNotice: String? = nil,
    prefsProblem: String? = nil,
    modsProblem: String? = nil,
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
    self.taDepotSnapshot = taDepotSnapshot
    self.copiedFeedback = copiedFeedback
    self.openingSteam = openingSteam
    self.using = using
    self.autoCloned = autoCloned
    self.importingConfig = importingConfig
    self.applyingDefaults = applyingDefaults
    self.syncingConfig = syncingConfig
    self.importingTeamArena = importingTeamArena
    self.collectingLogs = collectingLogs
    self.installingModID = installingModID
    self.problem = problem
    self.configProblem = configProblem
    self.configNotice = configNotice
    self.prefsProblem = prefsProblem
    self.modsProblem = modsProblem
    self.openedOn = openedOn
    self.metalHUD = status["pref_metal_hud"] == "1"
    self.frameCap = Q3NativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .fps125
    self.skipLauncher = status["pref_skip_launcher"] == "1"
    self.debugLogging = status["pref_debug_logging"] == "1"
    let parsedMods = Q3NativeMod.parseList(status["mods_list"])
    self.mods = parsedMods
    let savedMod = status["pref_mod"] ?? status["mod_selected"] ?? "baseq3"
    self.selectedMod = Self.resolvedLaunchMod(selected: savedMod, availableMods: parsedMods)
    let parsedCatalog = Q3NativeCatalogMod.parseCatalog(status["mod_catalog"])
    self.modCatalog = parsedCatalog
    if let explicit = selectedCatalogModID, parsedCatalog.contains(where: { $0.id == explicit }) {
      self.selectedCatalogModID = explicit
    } else if let firstAvailable = parsedCatalog.first(where: { !$0.installed }) {
      self.selectedCatalogModID = firstAvailable.id
    } else {
      self.selectedCatalogModID = parsedCatalog.first?.id ?? Q3NativeCatalogMod.defaults[0].id
    }
  }

  private static var homeDirectoryPath: String {
    if let envHome = ProcessInfo.processInfo.environment["HOME"], !envHome.isEmpty {
      return envHome
    }
    return NSHomeDirectory()
  }

  private static var defaultSteamAppBundleDepotURL: URL {
    URL(fileURLWithPath: homeDirectoryPath, isDirectory: true)
      .appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2200/depot_2201", isDirectory: true)
  }

  private static var defaultSteamLegacyDepotURL: URL {
    URL(fileURLWithPath: homeDirectoryPath, isDirectory: true)
      .appendingPathComponent("Library/Application Support/Steam/steamapps/content/app_2200/depot_2201", isDirectory: true)
  }

  private static var defaultSteamAppBundleTADepotURL: URL {
    URL(fileURLWithPath: homeDirectoryPath, isDirectory: true)
      .appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2350/depot_2351", isDirectory: true)
  }

  private static var defaultSteamLegacyTADepotURL: URL {
    URL(fileURLWithPath: homeDirectoryPath, isDirectory: true)
      .appendingPathComponent("Library/Application Support/Steam/steamapps/content/app_2350/depot_2351", isDirectory: true)
  }

  var depotCandidateURLs: [URL] {
    if let env = ProcessInfo.processInfo.environment["Q3N_STEAM_DEPOT"], !env.isEmpty {
      return [URL(fileURLWithPath: env, isDirectory: true)]
    }
    var raw: [URL] = []
    if let fromStatus = status["depot_dir"], !fromStatus.isEmpty {
      raw.append(URL(fileURLWithPath: fromStatus, isDirectory: true))
    }
    raw.append(Self.defaultSteamAppBundleDepotURL)
    raw.append(Self.defaultSteamLegacyDepotURL)
    return Self.deduplicateURLs(raw)
  }

  var taDepotCandidateURLs: [URL] {
    if let env = ProcessInfo.processInfo.environment["Q3N_STEAM_TA_DEPOT"], !env.isEmpty {
      return [URL(fileURLWithPath: env, isDirectory: true)]
    }
    var raw: [URL] = []
    if let fromStatus = status["ta_depot_dir"], !fromStatus.isEmpty {
      raw.append(URL(fileURLWithPath: fromStatus, isDirectory: true))
    }
    raw.append(Self.defaultSteamAppBundleTADepotURL)
    raw.append(Self.defaultSteamLegacyTADepotURL)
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

  var taDepotURL: URL {
    taDepotCandidateURLs.first ?? Self.defaultSteamAppBundleTADepotURL
  }

  var isDepotGuide: Bool {
    if case .depotGuide = phase { return true }
    return false
  }

  var depotGuideKind: Q3NativeDepotKind {
    if case let .depotGuide(kind) = phase { return kind }
    return .baseq3
  }

  var depotState: String { status["depot"] ?? "absent" }
  var depotPaks: Int { Int(status["depot_paks"] ?? "") ?? 0 }
  var depotFound: Bool { depotState == "found" || status["depot_copied"] == "1" || depotSnapshot.allReady }
  var steamInstallFound: Bool { status["steam"] == "found" || status["steam_copied"] == "1" }
  var steamInstallDir: String { status["steam_dir"] ?? "" }
  var missionpackReady: Bool { status["missionpack_ready"] == "1" }
  var taDepotState: String { status["ta_depot"] ?? "absent" }
  var taDepotFound: Bool { taDepotState == "found" || taDepotSnapshot.allReady }
  var taSteamFound: Bool { status["ta_steam"] == "found" }
  var taAvailableToImport: Bool { readyOn != nil && !missionpackReady && (taDepotFound || taSteamFound) }

  private var folderLines: [String: String] { looked ?? status }
  var folder: String? { folderLines["folder"].flatMap { $0.isEmpty ? nil : $0 } }
  var folderState: String { folderLines["folder_state"] ?? "none" }
  var folderMessage: String { folderLines["folder_message"] ?? "" }
  var folderHasTeamArena: Bool { folderLines["folder_missionpack"] == "1" }

  var readyOn: Source? { status["ready"] == "1" ? Source(rawValue: status["source"] ?? "") : nil }
  var inUse: Source? { openedOn != nil && openedOn == readyOn ? openedOn : nil }
  var busyState: String { status["busy"] ?? "" }
  var backendInstallingModID: String? {
    let prefix = "install-mod-"
    guard busyState.hasPrefix(prefix) else { return nil }
    let id = String(busyState.dropFirst(prefix.count))
    return id.isEmpty ? nil : id
  }
  var activeInstallingModID: String? { installingModID ?? backendInstallingModID }
  var isInstallingMod: Bool { activeInstallingModID != nil }
  var fetching: Bool { using || importingTeamArena || (!busyState.isEmpty && backendInstallingModID == nil) }

  var selectedCatalogMod: Q3NativeCatalogMod {
    if let match = modCatalog.first(where: { $0.id == selectedCatalogModID }) {
      return match
    }
    return modCatalog.first ?? Q3NativeCatalogMod.defaults[0]
  }

  var installingModLabel: String {
    guard let id = activeInstallingModID else { return "Downloading mod…" }
    if let entry = modCatalog.first(where: { $0.id == id }) {
      return "Downloading \(entry.name)…"
    }
    return "Downloading mod…"
  }

  var isConfigBusy: Bool { importingConfig || applyingDefaults || syncingConfig }
  var canApplyDefaults: Bool {
    loaded && !isConfigBusy && !fetching && !isInstallingMod && playing == nil
  }
  var canSyncConfigToMods: Bool {
    loaded && !isConfigBusy && !fetching && !isInstallingMod && playing == nil && homeConfigPresent && mods.count > 1
  }
  var canInstallSelectedCatalogMod: Bool {
    loaded && !isInstallingMod && !fetching && playing == nil && !isConfigBusy &&
      modCatalog.contains(where: { $0.id == selectedCatalogModID })
  }

  var importProgress: Q3NativeByteProgress? {
    guard let done = Int64(status["import_bytes"] ?? ""),
          let total = Int64(status["import_total"] ?? ""), total > 0 else { return nil }
    return Q3NativeByteProgress(done: min(done, total), total: total)
  }

  var playsAtOnce: Bool { readyOn == choice && !(choice == .folder && looked != nil) }

  var canPlaySelected: Bool {
    switch choice {
    case .depot: return depotFound
    case .steam: return steamInstallFound
    case .folder: return folderState == "ok"
    }
  }

  var showModPicker: Bool { mods.count > 1 }

  var selectedModDisplayName: String {
    if let match = mods.first(where: { $0.id.lowercased() == selectedMod.lowercased() }) {
      return match.name
    }
    return Q3NativeMod.displayName(for: selectedMod)
  }

  private func nonEmpty(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
  }

  var inUsePath: String? { nonEmpty(status["in_use_path"]) }
  var inUseLabel: String? { nonEmpty(status["in_use_label"]) }
  var depotDir: String? { nonEmpty(status["depot_dir"]) }
  var taDepotDir: String? { nonEmpty(status["ta_depot_dir"]) }
  var taSteamDir: String? { nonEmpty(status["ta_steam_dir"]) }
  var modsDir: String? { nonEmpty(status["mods_dir"]) ?? nonEmpty(status["home_dir"]) }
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

  var taImportDisplayPath: String? {
    if taDepotFound {
      return taDepotSnapshot.depotURL?.path ?? taDepotDir ?? taDepotURL.path
    }
    if taSteamFound {
      return taSteamDir
    }
    return nil
  }

  var steamInstallSourceLabel: String {
    if readyOn == .steam, let label = inUseLabel { return label }
    if let range = steamInstallDir.range(of: "/CrossOver/Bottles/") {
      let rest = steamInstallDir[range.upperBound...]
      let name = rest.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
      return name.isEmpty ? "CrossOver" : "CrossOver (\(name))"
    }
    if steamInstallDir.contains("CrossOver") { return "CrossOver" }
    return "Steam Library"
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
    watcherToken += 1
    watcher?.stop()
    watcher = nil
    taWatcher?.stop()
    taWatcher = nil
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
    let parsedMods = Q3NativeMod.parseList(values["mods_list"])
    mods = parsedMods
    let parsedCatalog = Q3NativeCatalogMod.parseCatalog(values["mod_catalog"])
    modCatalog = parsedCatalog
    if first {
      if let firstAvailable = parsedCatalog.first(where: { !$0.installed }) {
        selectedCatalogModID = firstAvailable.id
      } else if let firstEntry = parsedCatalog.first {
        selectedCatalogModID = firstEntry.id
      }
    } else if !parsedCatalog.contains(where: { $0.id == selectedCatalogModID }), let firstEntry = parsedCatalog.first {
      selectedCatalogModID = firstEntry.id
    }
    if generation == prefsGeneration && !hasPendingPrefsSave {
      if let rawHUD = values["pref_metal_hud"] {
        metalHUD = rawHUD == "1"
      }
      if let rawFPS = values["pref_fps"] {
        frameCap = Q3NativeFrameCap(rawValue: rawFPS) ?? .fps125
      }
      if let rawSkip = values["pref_skip_launcher"] {
        skipLauncher = rawSkip == "1"
      }
      if let rawDebug = values["pref_debug_logging"] {
        debugLogging = rawDebug == "1"
      }
      if let rawMod = values["pref_mod"] ?? values["mod_selected"] {
        selectedMod = Self.resolvedLaunchMod(selected: rawMod, availableMods: parsedMods)
      }
    } else if !parsedMods.contains(where: { $0.id.lowercased() == selectedMod.lowercased() }) {
      selectedMod = "baseq3"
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

  func setFrameCap(_ cap: Q3NativeFrameCap) {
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

  func setSelectedMod(_ modID: String) {
    guard loaded, Q3NativeMod.isValidID(modID) else { return }
    let resolved = Self.resolvedLaunchMod(selected: modID, availableMods: mods)
    guard selectedMod != resolved else { return }
    selectedMod = resolved
    queuePrefUpdate(key: "mod", value: resolved)
  }

  static func resolvedLaunchMod(selected: String, availableMods: [Q3NativeMod]) -> String {
    guard Q3NativeMod.isValidID(selected) else { return "baseq3" }
    let lower = selected.lowercased()
    guard lower != "baseq3" else { return "baseq3" }
    if let match = availableMods.first(where: { $0.id.lowercased() == lower }) {
      return match.id
    }
    return "baseq3"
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
      alert.informativeText = "Saved \((zip as NSString).lastPathComponent) to \(folder). Attach it to a GitHub issue for troubleshooting.\n\nPersonal paths, names, CD keys, IP addresses, Steam IDs, and passwords are redacted."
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
      env["Q3N_SCREEN_LIMIT"] = limit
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

  func openModsFolder() {
    guard !preview else { return }
    guard let dir = modsDir else {
      modsProblem = "Mods folder is not available yet."
      return
    }
    modsProblem = nil
    if !revealFolder(URL(fileURLWithPath: dir)) {
      modsProblem = "Mods folder could not be opened."
    }
  }

  func selectCatalogMod(_ modID: String) {
    guard !isInstallingMod, modCatalog.contains(where: { $0.id == modID }) else { return }
    selectedCatalogModID = modID
    modsProblem = nil
  }

  func installSelectedCatalogMod(completion: (@MainActor (Bool) -> Void)? = nil) {
    installMod(selectedCatalogModID, completion: completion)
  }

  func installMod(_ modID: String, completion: (@MainActor (Bool) -> Void)? = nil) {
    guard !preview, !isInstallingMod, !fetching, playing == nil, !isConfigBusy, let script else {
      completion?(false)
      return
    }
    guard modCatalog.contains(where: { $0.id == modID }) else {
      modsProblem = "Unknown mod selection."
      completion?(false)
      return
    }
    modsProblem = nil
    installingModID = modID
    let env = ProcessInfo.processInfo.environment
    Task { [weak self] in
      let result = await Backend.run(script: script, arguments: ["install-mod", modID], environment: env)
      guard let self else { return }
      let ok = (result.code == 0)
      if !ok {
        self.modsProblem = Backend.reason(in: result.output) ?? "Mod could not be installed."
      }
      let generation = self.prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      self.applyStatus(values, generation: generation)
      self.installingModID = nil
      completion?(ok)
    }
  }

  func chooseConfigFolder() {
    guard !preview, !isConfigBusy, !fetching, !isInstallingMod, playing == nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a folder containing Quake III Arena .cfg files."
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
    guard !preview, !isConfigBusy, !fetching, !isInstallingMod, playing == nil, let script else {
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
      if !ok {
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
      let result = await Backend.run(script: script, arguments: ["apply-defaults"], environment: env)
      applyingDefaults = false
      let ok = (result.code == 0)
      if ok {
        configNotice = "Applied"
      } else {
        configProblem = Backend.reason(in: result.output) ?? "Starter Config could not be applied."
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      completion?(ok)
    }
  }

  func syncConfigToMods(completion: (@MainActor (Bool) -> Void)? = nil) {
    guard !preview, canSyncConfigToMods, let script else {
      completion?(false)
      return
    }
    configProblem = nil
    configNotice = nil
    syncingConfig = true
    let env = ProcessInfo.processInfo.environment
    Task {
      let result = await Backend.run(script: script, arguments: ["sync-config"], environment: env)
      syncingConfig = false
      let ok = (result.code == 0)
      if ok {
        configNotice = "Synced"
      } else {
        configProblem = Backend.reason(in: result.output) ?? "Config could not be synced to mods."
      }
      let generation = prefsGeneration
      let values = Backend.values(await Backend.capture(script: script, arguments: ["source"], environment: env))
      applyStatus(values, generation: generation)
      completion?(ok)
    }
  }

  func importTeamArena(depotOverride: URL? = nil, completion: (@MainActor (Bool) -> Void)? = nil) {
    guard !preview, !fetching, !isConfigBusy, !isInstallingMod, playing == nil, let script else {
      completion?(false)
      return
    }
    problem = nil
    importingTeamArena = true
    var env = ProcessInfo.processInfo.environment
    if let depotOverride {
      env["Q3N_STEAM_TA_DEPOT"] = depotOverride.path
    }
    Task {
      let result = await Backend.run(script: script, arguments: ["import", "missionpack"], environment: env)
      importingTeamArena = false
      let ok = (result.code == 0)
      if !ok {
        problem = Backend.reason(in: result.output) ?? "Team Arena files could not be imported."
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
    guard playing == nil, !fetching, !isInstallingMod else { return }
    choice = source
    problem = nil
  }

  func select(_ source: Source) {
    guard playing == nil, !fetching, !isInstallingMod else { return }
    choice = source
    problem = nil
    if source == .folder && folder == nil {
      chooseFolder()
    }
  }

  func chooseFolder() {
    guard playing == nil, !fetching, !isInstallingMod else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose a Quake III Arena folder or pak0.pk3."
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

  func startSteamDepotGuide(for kind: Q3NativeDepotKind = .baseq3) {
    guard !fetching, !isInstallingMod, playing == nil else { return }
    problem = nil
    if kind == .baseq3 {
      choice = .depot
    }
    autoCloned = false
    autoCloneTriggered = false
    phase = .depotGuide(kind)
    copyDepotCommand(for: kind)
    if !preview {
      refreshSteamApp()
      if steamApp == .absent {
        problem = Self.steamNotInstalledProblem
      } else if !openURL(Q3NativeArt.steamConsoleURL) {
        problem = "Steam could not be opened. Install Steam from store.steampowered.com first."
      }
      startDepotWatcher(for: kind)
    }
  }

  func openGetSteam() {
    guard !preview else { return }
    problem = nil
    if !openURL(Q3NativeArt.getSteamURL) {
      problem = "Could not open store.steampowered.com."
    }
  }

  func copyDepotCommand(for kind: Q3NativeDepotKind? = nil) {
    let resolved = kind ?? depotGuideKind
    if !preview {
      copyToClipboard(resolved.command)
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
    if !openURL(Q3NativeArt.steamConsoleURL) {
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
    watcherToken += 1
    watcher?.stop()
    watcher = nil
    taWatcher?.stop()
    taWatcher = nil
    autoCloneTriggered = false
    phase = .choices
    problem = nil
    if !preview {
      activateWindow()
    }
  }

  func retryDepotImport(for kind: Q3NativeDepotKind? = nil) {
    let resolved = kind ?? depotGuideKind
    guard phase == .depotGuide(resolved), !using, !importingTeamArena else { return }
    problem = nil
    startDepotWatcher(for: resolved)
  }

  private func startDepotWatcher(for kind: Q3NativeDepotKind, afterFailure failed: Q3NativeDepotSnapshot? = nil) {
    watcherToken += 1
    let token = watcherToken
    watcher?.stop()
    watcher = nil
    taWatcher?.stop()
    taWatcher = nil

    switch kind {
    case .baseq3:
      let primary = Q3NativeDepotWatcher(kind: .baseq3, depotURLs: depotCandidateURLs) { [weak self] snapshot in
        guard let self, self.watcherToken == token else { return }
        self.depotSnapshot = snapshot
        if snapshot != failed && snapshot.allReady && !self.autoCloneTriggered && !self.using {
          self.autoCloneTriggered = true
          self.watcherToken += 1
          self.watcher?.stop()
          self.watcher = nil
          self.taWatcher?.stop()
          self.taWatcher = nil
          let taOverride = self.taDepotSnapshot.allReady ? self.taDepotSnapshot.depotURL : nil
          self.runImport(.depot, depotOverride: snapshot.depotURL, taDepotOverride: taOverride) { [weak self] ok in
            guard let self else { return }
            if ok {
              self.openedOn = .depot
              self.autoCloned = true
              self.phase = .choices
              self.activateWindow()
            } else if self.phase == .depotGuide(.baseq3) {
              self.autoCloneTriggered = false
              self.startDepotWatcher(for: .baseq3, afterFailure: snapshot)
            }
          }
        }
      }
      watcher = primary
      primary.start()

      let secondary = Q3NativeDepotWatcher(kind: .missionpack, depotURLs: taDepotCandidateURLs) { [weak self] snapshot in
        guard let self, self.watcherToken == token else { return }
        self.taDepotSnapshot = snapshot
      }
      taWatcher = secondary
      secondary.start()

    case .missionpack:
      let taOnly = Q3NativeDepotWatcher(kind: .missionpack, depotURLs: taDepotCandidateURLs) { [weak self] snapshot in
        guard let self, self.watcherToken == token else { return }
        self.taDepotSnapshot = snapshot
        if snapshot != failed && snapshot.allReady && !self.autoCloneTriggered && !self.importingTeamArena {
          self.autoCloneTriggered = true
          self.watcherToken += 1
          self.taWatcher?.stop()
          self.taWatcher = nil
          self.importTeamArena(depotOverride: snapshot.depotURL) { [weak self] ok in
            guard let self else { return }
            if ok {
              self.autoCloned = true
              self.phase = .choices
              self.activateWindow()
            } else if self.phase == .depotGuide(.missionpack) {
              self.autoCloneTriggered = false
              self.startDepotWatcher(for: .missionpack, afterFailure: snapshot)
            }
          }
        }
      }
      taWatcher = taOnly
      taOnly.start()
    }
  }

  func play() {
    guard playing == nil, !fetching, !isConfigBusy, !isInstallingMod, canPlaySelected else { return }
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
    taDepotOverride: URL? = nil,
    completion: (@MainActor (Bool) -> Void)? = nil
  ) {
    guard !preview, !using, let script else { return }
    problem = nil
    using = true
    var args = ["use", source.rawValue]
    if let folder, source == .folder { args.append(folder) }
    var env = ProcessInfo.processInfo.environment
    if source == .depot, let depotOverride {
      env["Q3N_STEAM_DEPOT"] = depotOverride.path
    }
    if let taDepotOverride {
      env["Q3N_STEAM_TA_DEPOT"] = taDepotOverride.path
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

  static func shouldSeedCPMAHUD(mod: String, homeDir: String?) -> Bool {
    guard mod.lowercased() == "cpma", let homeDir, !homeDir.isEmpty else { return false }
    let fm = FileManager.default
    let cpmaDir = URL(fileURLWithPath: homeDir).appendingPathComponent("cpma")
    let hudPath = cpmaDir.appendingPathComponent("hud/q3mac4k.cfg").path
    let cfgPath = cpmaDir.appendingPathComponent("q3config.cfg").path
    return fm.fileExists(atPath: hudPath) && !fm.fileExists(atPath: cfgPath)
  }

  static func launchArguments(
    frameCap: Q3NativeFrameCap,
    mod: String,
    debugLogging: Bool,
    homeDir: String? = nil
  ) -> String {
    var parts = ["+set", "com_maxfps", frameCap.rawValue]
    if Q3NativeMod.isValidID(mod) && mod.lowercased() != "baseq3" {
      parts += ["+set", "fs_game", mod]
    }
    if shouldSeedCPMAHUD(mod: mod, homeDir: homeDir) {
      parts += ["+set", "ch_file", "q3mac4k"]
    }
    if debugLogging {
      parts += ["+set", "logfile", "2"]
    }
    return parts.joined(separator: " ")
  }

  static func applyLaunchEnvironment(
    metalHUD: Bool,
    frameCap: Q3NativeFrameCap,
    mod: String,
    debugLogging: Bool = false,
    homeDir: String? = nil,
    environment: [String: String]? = nil
  ) {
    if metalHUD {
      setenv("MTL_HUD_ENABLED", "1", 1)
    } else {
      unsetenv("MTL_HUD_ENABLED")
    }
    setenv("Q3N_FPS", frameCap.rawValue, 1)
    setenv("Q3N_FPS_IN_ARGS", "1", 1)
    let env = environment ?? ProcessInfo.processInfo.environment
    let resolvedHomeDir: String?
    if let homeDir, !homeDir.isEmpty {
      resolvedHomeDir = homeDir
    } else if let envHome = env["Q3N_HOME"], !envHome.isEmpty {
      resolvedHomeDir = envHome
    } else {
      resolvedHomeDir = nil
    }
    let launchArgs = launchArguments(
      frameCap: frameCap,
      mod: mod,
      debugLogging: debugLogging,
      homeDir: resolvedHomeDir
    )
    setenv("Q3N_LAUNCH_ARGS", launchArgs, 1)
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
    rotateLogFile(atPath: (logsDir as NSString).appendingPathComponent("q3-native.log"))
    if debugLogging {
      rotateLogFile(atPath: (logsDir as NSString).appendingPathComponent("flip-trace.log"))
      let flipTrace = (logsDir as NSString).appendingPathComponent("flip-trace.log")
      setenv("Q3M_DEBUG", "1", 1)
      setenv("Q3M_STATS", "250", 1)
      setenv("Q3M_FLIP_TRACE", flipTrace, 1)
    } else {
      unsetenv("Q3M_DEBUG")
      unsetenv("Q3M_STATS")
      unsetenv("Q3M_FLIP_TRACE")
    }
  }

  private func becomeTheGame() {
    guard !preview else { return }
    if applauncher_is_window() == 0 {
      playing = nil
      problem = "This window was opened by itself, not by \(Q3NativeArt.name): there is no game to start from here."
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
    let launchMod = Self.resolvedLaunchMod(selected: selectedMod, availableMods: mods)
    Self.applyLaunchEnvironment(
      metalHUD: metalHUD,
      frameCap: frameCap,
      mod: launchMod,
      debugLogging: debugLogging,
      homeDir: modsDir
    )
    _ = applauncher_play(CommandLine.unsafeArgv)
    playing = nil
    problem = "\(Q3NativeArt.name) could not be started: \(String(cString: strerror(errno)))."
    start()
  }
}
