// A game on the shared backend (scripts/qom.zsh, docs/platform.md): one Wine engine, one bottle
// and one Steam for every game. This is a Steam game's state for a window, whichever game it
// is; a game's own model adds its settings on top (Quake 4's is the first). Everything it does
// is a command of the backend; it reads the backend's "@" lines and its name=value status and
// keeps no second truth of its own. The folders are the backend's too: the model knows none.
//
//   status <game>               the shared steps and the game's lines
//   install | repair | uninstall <game>      long: "@step", "@progress", "@error", "@done"
//   play <game>, steam          Steam and the game; stop asks before it ends a game
//   set <game> <key> <value>    a setting, the game's own or a shared one
//   app-open, app-close         that an app's window is open: Steam lives while one is
//
// What the backend does that a window therefore does not: when a game it started has gone it
// puts the game's own things back and quits Steam by the rule (after-game).

import AppKit
import Combine
import SwiftUI

@MainActor
class PlatformGame: ObservableObject, SteamGame {
  let game: String        // the backend's name for it: quake4
  let gameName: String    // Quake 4
  let appName: String     // the app this model works for: its alerts carry the name

  @Published var status: [String: String] = [:]
  @Published var loaded = false
  @Published var operation: GameOperation?
  @Published var stepIndex = 0
  @Published var progress: ByteProgress?
  @Published var failure: String?
  @Published var playError: String?
  @Published var launching = false
  let old = OldInstallGate()                // the question about a QL on Mac 0.1.0 install (OldInstall.swift)
  private var oldWatch: AnyCancellable?
  private var cancelAsked = false           // the running command was told to stop from here
  var asksAboutOldInstall = true            // false inside the pack: its window asks, once for all games
  var mayInstall: () -> Bool = { true }     // inside the pack: its window says whether an install may start now
  var sharedWith: String?                   // who else has the shared parts, where the window around knows better than the backend
  @Published var settingBusy = false
  @Published var stopping = false
  @Published var launchProblem: LaunchProblem?
  @Published var settingError: (key: String, message: String)?   // a setting the backend refused, for its row

  let script: URL
  let isPreview: Bool
  private var process: Process?
  private var lastError: String?
  private var timer: Timer?
  private var refreshing = false
  private var ticks = 0
  private var startAsked: Date?
  private var installPageOpened = false   // Install has run to its end here: Steam shows the game's page

  // In a window of several games one status is asked for all of them and handed to each
  // (`apply`): such a game has no timer of its own, and when it wants a fresh status it asks
  // whoever feeds it.
  var feeder: (() -> Void)?

  init(game: String, gameName: String, appName: String, script: URL) {
    self.game = game
    self.gameName = gameName
    self.appName = appName
    self.script = script
    isPreview = false
    wireOld()
  }

  // the gate reads the backend's word from this model's status, and a change of it is a change here
  private func wireOld() {
    old.thereNow = { [weak self] in self.map { OldInstallGate.there(in: $0.status) } ?? false }
    oldWatch = old.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
  }

  // A fixed state, for the renders: no backend, no timer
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

  // MARK: What a window asks

  // The shared parts are there (another game's app may have put them there)
  var sharedInstalled: Bool { status["engine"] == "ok" && status["bottle"] == "ok" && status["steam"] == "ok" }

  var phase: GamePhase {
    if operation == .install || operation == .repair || operation == .move || failure != nil { return .working }
    if !loaded { return .loading }
    guard sharedInstalled else { return .setup }
    // a start that is under way stays on Play's screen, also while Steam updates the game first
    if status["game"] == "ok" || starting { return .ready }
    // Steam is at the game, or shows its install page because Install has just run here
    if status["game"] == "downloading" || (installPageOpened && sessionRunning) { return .waitingForGame }
    return .setup
  }

  // What is on this Mac already is said so, with whose it is too where the backend names it
  // (or where the window around does: the pack says "the other games")
  var steps: [InstallStep] {
    let here = (sharedWith ?? status["shared"]).map { "Already here, shared with \($0)" } ?? "Already here"
    func step(_ id: Int, _ title: String, _ key: String, _ detail: String = "") -> InstallStep {
      let there = status[key] == "ok"
      return InstallStep(id: id, title: title, detail: there ? here : detail, there: there)
    }
    let all = [
      step(1, "Wine, to run Windows programs", "engine", "126 MB download"),
      step(2, "Graphics for \(gameName) on Metal", "components"),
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
  // the backend's logs folder; nil until it has said where that is
  var logsFolder: URL? { status["logs"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } }

  // MARK: Status

  func start() {
    guard !isPreview, feeder == nil else { return }
    refresh()
    // Every two seconds; every second while the game is being started, so that its stages show;
    // every ten while the game draws: a status is a handful of short processes, and a program
    // that wakes up on a timer beside the game is what cost it frames before.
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

  // A status of this game (the shared lines and its own, without its name in front): everything
  // a new status means, whoever asked for it.
  func apply(_ new: [String: String]) {
    guard !new.isEmpty else { return }
    var values = new
    // a status that was on its way while Play ran does not know of the start yet
    if (values["launch"] ?? "").isEmpty, values["game_running"] != "yes", let asked = startAsked,
       Date().timeIntervalSince(asked) < 3 {
      values["launch"] = "steam"
    }
    status = values
    loaded = true
    if !sessionRunning { installPageOpened = false }
    // the backend says once that a start did not get to the game
    switch values["launch"] {
    case "failed": launchProblem = .failed
    case "stalled": launchProblem = .stalled
    case "steamstuck": launchProblem = .stuck
    default: if gameRunning { launchProblem = nil }
    }
  }

  // A build for trying things out carries a folder of its own in its Info.plist (QOMTestRoot,
  // put there by its build script): the backend then keeps everything under that folder and
  // looks for an older install only there. Such a build never touches what an installed app
  // has, however it is started (Finder and an updater's relaunch hand on no environment).
  static var testRoot: String? {
    (Bundle.main.object(forInfoDictionaryKey: "QOMTestRoot") as? String).flatMap { $0.hasPrefix("/") ? $0 : nil }
  }

  // The display Wine calls the main one, in pixels and in points, for the backend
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

  // MARK: Install, repair, uninstall (long: the window follows their lines)

  func run(_ operation: GameOperation) {
    guard self.operation == nil, !isPreview else { return }
    // (every way to an install comes through here: the button, Try Again, a box of the pack)
    if operation == .install, !mayInstall() { return }
    // an install that would make a second Steam beside QL on Mac 0.1.0's asks first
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
      // (the backend moves files of an installed game only when the caller says it means it)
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
      // a moment for the last lines to arrive from the pipe
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
        MainActor.assumeIsolated {
          guard let self else { return }
          let lastError = self.lastError
          self.process = nil
          self.operation = nil
          self.progress = nil
          // (stopped from here, by a signal, or by the backend's own word)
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

  // MARK: A QL on Mac 0.1.0 install (kit/Sources/OldInstall.swift)

  // The window shows the question in Install's place
  var asksOldInstall: Bool {
    asksAboutOldInstall && operation == nil && failure == nil && phase == .setup && old.isOpen
  }

  // Cancel: the backend and what it started get SIGTERM (its process group); it ends the step
  // and keeps the steps that were done
  func cancel() {
    guard let process else { return }
    cancelAsked = true
    Backend.stop(process)
  }

  // MARK: Short commands

  // Runs one command of the backend and hands back what it printed and how it ended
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
      // until the next status says where the start is, so that the button does not flash "Play"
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

  // Quit Steam. The backend does not end a game or a download without being told twice: it
  // answers with its question, the window asks it, and a yes says "force".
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

  // How the backend's question is put to the person: an alert. (A test puts its own answer here.)
  var ask: (String) -> Bool = { question in
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Quit Steam?"
    alert.informativeText = question
    alert.addButton(withTitle: "Quit Steam")
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
  }

  // The same for quitting the app while a long command runs
  lazy var askQuit: (String) -> Bool = { [name = self.appName] question in
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = "Quit \(name)?"
    alert.informativeText = question
    alert.addButton(withTitle: "Quit")
    alert.addButton(withTitle: "Cancel")
    return alert.runModal() == .alertFirstButtonReturn
  }

  // A setting, the game's own or a shared one: the control answers at once, the backend's next
  // status confirms it or puts the control back, and what the backend refused is said at its row.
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

  // MARK: The app's window, for Steam's life

  // The backend keeps Steam while an app's window is open. `name` is the app's own word
  // (letters, digits, - and _).
  func appOpened(_ name: String) {
    command(["app-open", name, String(ProcessInfo.processInfo.processIdentifier)])
  }

  // The window has closed: if it was the last app's, the backend quits Steam unless a game runs
  // or Steam downloads.
  func appClosed(_ name: String, then: @escaping () -> Void = {}) {
    command(["app-close", name]) { _, _ in then() }
  }

  // The app is asked to quit. What becomes of Steam is the backend's rule, not a question of
  // this window. Only a long command that is under way is asked about, because quitting stops
  // it (`quitQuestion` says what would stop; nil asks nothing). `reply` gets false for a no.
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
    // the stopped command has to be gone before the next one: the backend does one at a time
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
