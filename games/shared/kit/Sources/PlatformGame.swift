import AppKit
import Combine
import SwiftUI

@MainActor
class PlatformGame: ObservableObject, SteamGame {
  let game: String
  let gameName: String
  let appName: String

  @Published var status: [String: String] = [:]
  @Published var loaded = false
  @Published var operation: GameOperation?
  @Published var stepIndex = 0
  @Published var progress: ByteProgress?
  @Published var failure: String?
  @Published var playError: String?
  @Published var launching = false
  let old = OldInstallGate()
  private var oldWatch: AnyCancellable?
  private var cancelAsked = false
  var asksAboutOldInstall = true
  var mayInstall: () -> Bool = { true }
  var sharedWith: String?
  @Published var settingBusy = false
  @Published var stopping = false
  @Published var launchProblem: LaunchProblem?
  @Published var settingError: (key: String, message: String)?

  let script: URL
  let isPreview: Bool
  private var process: Process?
  private var lastError: String?
  private var timer: Timer?
  private var refreshing = false
  private var ticks = 0
  private var startAsked: Date?
  private var installPageOpened = false

  var feeder: (() -> Void)?

  init(game: String, gameName: String, appName: String, script: URL) {
    self.game = game
    self.gameName = gameName
    self.appName = appName
    self.script = script
    isPreview = false
    wireOld()
  }

  private func wireOld() {
    old.thereNow = { [weak self] in self.map { OldInstallGate.there(in: $0.status) } ?? false }
    oldWatch = old.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
  }

  init(game: String, gameName: String, appName: String, previewStatus: [String: String], loaded: Bool = true,
       operation: GameOperation? = nil, stepIndex: Int = 0, progress: ByteProgress? = nil, failure: String? = nil,
       playError: String? = nil, launchProblem: LaunchProblem? = nil, launching: Bool = false, stopping: Bool = false) {
    self.game = game
    self.gameName = gameName
    self.appName = appName
    script = URL(fileURLWithPath: "/dev/null")
    isPreview = true
    status = previewStatus
    self.loaded = loaded
    self.operation = operation
    self.stepIndex = stepIndex
    self.progress = progress
    self.failure = failure
    self.playError = playError
    self.launchProblem = launchProblem
    wireOld()
    self.launching = launching
    self.stopping = stopping
  }

  var sharedInstalled: Bool { status["engine"] == "ok" && status["bottle"] == "ok" && status["steam"] == "ok" }

  var phase: GamePhase {
    if operation == .install || operation == .repair || operation == .move || failure != nil { return .working }
    if !loaded { return .loading }
    guard sharedInstalled else { return .setup }
    if status["game"] == "ok" || starting { return .ready }
    if status["game"] == "downloading" || (installPageOpened && sessionRunning) { return .waitingForGame }
    return .setup
  }

  var steps: [InstallStep] {
    let here = (sharedWith ?? status["shared"]).map { "Already here, shared with \($0)" } ?? "Already here"
    func step(_ id: Int, _ title: String, _ key: String, _ detail: String = "") -> InstallStep {
      let there = status[key] == "ok"
      return InstallStep(id: id, title: title, detail: there ? here : detail, there: there)
    }
    let all = [
      step(1, "Wine, to run Windows programs", "engine", "126 MB download"),
      step(2, "Graphics for \(gameName)", "components"),
      step(3, "A Windows environment for the game", "bottle"),
      step(4, "Steam, from Valve", "steam"),
      InstallStep(id: 5, title: "\(gameName), in Steam", detail: "You sign in and install it there"),
    ]
    return operation == .repair ? Array(all.prefix(3)) : all
  }

  var sessionRunning: Bool { status["session"] == "running" }
  var gameRunning: Bool { status["game_running"] == "yes" }
  var steamSignedIn: Bool { status["steam_login"] == "yes" }
  var launchStage: String {
    let stage = status["launch"] ?? ""
    return stage == "failed" || stage == "stalled" || stage == "steamstuck" ? "" : stage
  }
  var gameDownload: ByteProgress? {
    guard let done = Int64(status["game_bytes"] ?? ""), let total = Int64(status["game_total"] ?? ""), total > 0 else { return nil }
    return ByteProgress(done: min(done, total), total: total)
  }
  var retina: Bool { status["retina"] != "off" }
  var displayScaled: Bool {
    guard let pixels = status["display_pixels"], let points = status["display_points"], !pixels.isEmpty else { return true }
    return pixels != points
  }
  var resolution: String {
    let value = (retina ? status["display_pixels"] : status["display_points"]) ?? ""
    return value.replacingOccurrences(of: "x", with: " × ")
  }
  var retinaWaits: Bool {
    guard sessionRunning, let applied = status["retina_applied"], !applied.isEmpty else { return false }
    return applied != (retina ? "on" : "off")
  }
  var steamInBackground: Bool { status["steambg"] != "off" }
  var quitSteamWithGame: Bool { status["quitsteam"] != "off" }
  var logsFolder: URL? { status["logs"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } }

  func start() {
    guard !isPreview, feeder == nil else { return }
    refresh()
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        self.ticks += 1
        let every = self.starting || self.launching ? 1 : self.gameRunning ? 10 : 2
        if self.ticks % every == 0 { self.refresh() }
      }
    }
  }

  func refresh() {
    guard !isPreview else { return }
    if let feeder {
      feeder()
      return
    }
    guard !refreshing else { return }
    refreshing = true
    let script = script
    let arguments = ["status", game]
    let environment = PlatformGame.environment()
    Task {
      let values = Backend.values(await Backend.capture(script: script, arguments: arguments, environment: environment))
      refreshing = false
      apply(values)
    }
  }

  func apply(_ new: [String: String]) {
    guard !new.isEmpty else { return }
    var values = new
    if (values["launch"] ?? "").isEmpty, values["game_running"] != "yes", let asked = startAsked,
       Date().timeIntervalSince(asked) < 3 {
      values["launch"] = "steam"
    }
    status = values
    loaded = true
    if !sessionRunning { installPageOpened = false }
    switch values["launch"] {
    case "failed": launchProblem = .failed
    case "stalled": launchProblem = .stalled
    case "steamstuck": launchProblem = .stuck
    default: if gameRunning { launchProblem = nil }
    }
  }

  static var testRoot: String? {
    (Bundle.main.object(forInfoDictionaryKey: "QOMTestRoot") as? String).flatMap { $0.hasPrefix("/") ? $0 : nil }
  }

  static func environment() -> [String: String] {
    var env = ProcessInfo.processInfo.environment
    if let root = testRoot { env["QOM_ROOT"] = root }
    if let screen = NSScreen.screens.first {
      let points = screen.frame.size
      let scale = screen.backingScaleFactor
      env["QOM_DISPLAY"] = "\(Int(points.width * scale))x\(Int(points.height * scale)) \(Int(points.width))x\(Int(points.height))"
    }
    return env
  }

  func run(_ operation: GameOperation) {
    guard self.operation == nil, !isPreview else { return }
    if operation == .install, !mayInstall() { return }
    if operation == .install, asksAboutOldInstall, !old.mayMakeSteam(then: { [weak self] in self?.run(.install) }) { return }
    self.operation = operation
    stepIndex = 0
    progress = nil
    failure = nil
    playError = nil
    lastError = nil

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    var environment = PlatformGame.environment()
    if operation == .move {
      process.arguments = [script.path, operation.rawValue]
      environment["QOM_CONFIRMED"] = "1"
    } else {
      process.arguments = [script.path, operation.rawValue, game]
    }
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    let reader = LineReader { [weak self] line in
      Task { @MainActor in
        guard let self else { return }
        if line.hasPrefix("@step ") {
          let parts = line.split(separator: " ")
          if parts.count >= 2, let n = Int(parts[1]) { self.stepIndex = n; self.progress = nil }
        } else if line.hasPrefix("@progress ") {
          let parts = line.split(separator: " ")
          if parts.count == 3, let done = Int64(parts[1]), let total = Int64(parts[2]), total > 0 {
            self.progress = ByteProgress(done: min(done, total), total: total)
          }
        } else if line.hasPrefix("@error ") {
          self.lastError = String(line.dropFirst(7))
        }
      }
    }
    pipe.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        reader.finish()
      } else {
        reader.feed(data)
      }
    }
    process.terminationHandler = { [weak self] finished in
      let code = finished.terminationStatus
      let cancelled = finished.terminationReason == .uncaughtSignal
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
        MainActor.assumeIsolated {
          guard let self else { return }
          let lastError = self.lastError
          self.process = nil
          self.operation = nil
          self.progress = nil
          let stopped = self.cancelAsked || cancelled || lastError == "Cancelled"
          self.cancelAsked = false
          if code != 0 && !stopped {
            if operation == .uninstall {
              self.playError = lastError
            } else {
              self.failure = lastError ?? "It stopped without saying why. The logs have the details."
            }
          }
          if stopped { self.stepIndex = 0 }
          if code == 0 && operation == .install { self.installPageOpened = true }
          self.refresh()
        }
      }
    }
    do {
      try process.run()
      self.process = process
    } catch {
      self.operation = nil
      failure = "The installer could not be started: \(error.localizedDescription)"
    }
  }

  var asksOldInstall: Bool {
    asksAboutOldInstall && operation == nil && failure == nil && phase == .setup && old.isOpen
  }

  func cancel() {
    guard let process else { return }
    cancelAsked = true
    Backend.stop(process)
  }

  func command(_ arguments: [String], then: @escaping (_ output: String, _ error: String?) -> Void = { _, _ in }) {
    guard !isPreview else { return }
    let script = script
    let environment = PlatformGame.environment()
    Task {
      let result = await Backend.run(script: script, arguments: arguments, environment: environment)
      refresh()
      let failed = result.code != 0 || !result.output.contains("@done")
      then(result.output, failed ? (Backend.error(in: result.output) ?? "That did not work. The logs have the details.") : nil)
    }
  }

  func play() {
    guard !launching else { return }
    launching = true
    playError = nil
    launchProblem = nil
    command(["play", game]) { [weak self] _, error in
      guard let self else { return }
      self.launching = false
      self.playError = error
      if error == nil && !self.gameRunning && self.status["launch", default: ""].isEmpty {
        self.startAsked = Date()
        self.status["launch"] = "steam"
      }
    }
  }

  func showSteam() {
    guard !launching else { return }
    launching = true
    playError = nil
    launchProblem = nil
    command(["steam"]) { [weak self] _, error in
      self?.launching = false
      self?.playError = error
    }
  }

  func stopSteam() { stopSteam(force: false) }

  func stopSteam(force: Bool, then: @escaping () -> Void = {}) {
    guard !stopping else { then(); return }
    stopping = true
    launchProblem = nil
    command(force ? ["stop", "force"] : ["stop"]) { [weak self] output, _ in
      guard let self else { return }
      self.stopping = false
      let question = output.split(separator: "\n").first { $0.hasPrefix("@confirm ") }.map { String($0.dropFirst(9)) }
      if let question, !force, self.ask(question) {
        self.stopSteam(force: true, then: then)
      } else {
        then()
      }
    }
  }

  var ask: (String) -> Bool = { question in
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Quit Steam?"
    alert.informativeText = question
    alert.addButton(withTitle: "Quit Steam")
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
  }

  lazy var askQuit: (String) -> Bool = { [name = self.appName] question in
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Quit \(name)?"
    alert.informativeText = question
    alert.addButton(withTitle: "Quit")
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
  }

  func set(_ key: String, _ value: String) {
    guard !settingBusy else { return }
    settingBusy = true
    settingError = nil
    status[key] = value
    command(["set", game, key, value]) { [weak self] _, error in
      self?.settingBusy = false
      if let error { self?.settingError = (key, error) }
    }
  }

  func showLogs() {
    guard let logsFolder else { return }
    try? FileManager.default.createDirectory(at: logsFolder, withIntermediateDirectories: true)
    NSWorkspace.shared.open(logsFolder)
  }

  func confirmUninstall() {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Uninstall \(gameName)?"
    alert.informativeText = "\(gameName) is removed from Steam's folder. Its configs are kept in \(appName)'s backups. Steam and the other games stay."
    alert.addButton(withTitle: "Uninstall")
    alert.addButton(withTitle: "Cancel")
    alert.buttons.first?.hasDestructiveAction = true
    if alert.runModal() == .alertFirstButtonReturn { run(.uninstall) }
  }

  func appOpened(_ name: String) {
    command(["app-open", name, String(ProcessInfo.processInfo.processIdentifier)])
  }

  func appClosed(_ name: String, then: @escaping () -> Void = {}) {
    command(["app-close", name]) { _, _ in then() }
  }

  var quitQuestion: String? {
    switch operation {
    case .install: return "The install stops. What is done is kept, and it goes on from there the next time."
    case .repair: return "The repair stops. It can be started again."
    case .move: return "The move stops. What is done is kept, and it goes on from there the next time."
    case .uninstall, nil: return nil
    }
  }

  func quit(app name: String, reply: @escaping (Bool) -> Void) {
    guard !isPreview else { reply(true); return }
    if let question = quitQuestion {
      guard askQuit(question) else { reply(false); return }
      cancel()
    }
    Task {
      var waited = 0
      while operation != nil && waited < 100 {
        try? await Task.sleep(nanoseconds: 100_000_000)
        waited += 1
      }
      appClosed(name) { reply(true) }
    }
  }
}
