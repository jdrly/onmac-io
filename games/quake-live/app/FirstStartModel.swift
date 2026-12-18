import AppKit
import Combine
import SwiftUI

@MainActor
final class FirstStartModel: ObservableObject {
  enum Source: String {
    case steam, folder, free
  }

  let game: NativeGame
  @Published var status: [String: String]
  @Published var loaded: Bool
  @Published var choice: Source
  @Published var playing: Source?
  @Published var gettingFromSteam = false
  @Published var problem: String?
  @Published private(set) var using = false
  @Published private(set) var looked: [String: String]?
  @Published private(set) var fetchProgress: ByteProgress?
  @Published private(set) var opening = false
  @Published var running = false
  var changed: () -> Void = {}
  var mayUseSteam: () -> Bool = { true }
  let old = OldInstallGate()
  @Published private(set) var checkingOld = false
  private var oldThere = false
  private var oldWatch: AnyCancellable?

  let inPack: Bool

  private let script: URL?
  private let backend: URL?
  private let preview: Bool
  private var timer: Timer?
  private var refreshing = false
  private var asked = 0
  private var verdictFrom: Int?
  private var openedOn: Source?
  private var fetch: Process?
  private var fetchLast: String?

  init(game: NativeGame, script: URL?, backend: URL?) {
    self.game = game
    self.script = script
    self.backend = backend
    inPack = false
    preview = false
    status = [:]
    loaded = false
    choice = .steam
    wireOld()
  }

  private func wireOld() {
    old.thereNow = { [weak self] in self?.oldThere ?? false }
    oldWatch = old.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
  }

  init(game: NativeGame, pack backend: URL) {
    self.game = game
    script = nil
    self.backend = backend
    inPack = true
    preview = false
    status = [:]
    loaded = false
    choice = .steam
  }

  init(game: NativeGame, status: [String: String], choice: Source? = nil, playing: Source? = nil,
       gettingFromSteam: Bool = false, problem: String? = nil, openedOn: Source? = nil, inPack: Bool = false,
       running: Bool = false, oldInstall: Bool = false) {
    self.game = game
    script = nil
    backend = nil
    self.inPack = inPack
    self.running = running
    preview = true
    self.status = status
    loaded = true
    self.choice = choice ?? Source(rawValue: status["source"] ?? "") ?? .steam
    self.playing = playing
    self.gettingFromSteam = gettingFromSteam
    oldThere = oldInstall
    wireOld()
    self.problem = problem
    self.openedOn = openedOn
  }

  var steam: String { status["steam"] ?? "absent" }
  var steamDownload: ByteProgress? { progress("steam_bytes", "steam_total") }
  var steamMessage: String { status["steam_message"] ?? "" }
  private var folderLines: [String: String] { looked ?? status }
  var folder: String? { folderLines["folder"].flatMap { $0.isEmpty ? nil : $0 } }
  var folderState: String { folderLines["folder_state"] ?? "none" }
  var folderMessage: String { folderLines["folder_message"] ?? "" }
  var importProgress: ByteProgress? { progress("import_bytes", "import_total") }
  var free: String { status["free"] ?? "absent" }
  var freeDownload: ByteProgress? { progress("free_bytes", "free_total") }
  var freeMessage: String { status["free_message"] ?? "" }

  var readyOn: Source? { status["ready"] == "1" ? Source(rawValue: status["source"] ?? "") : nil }
  var inUse: Source? { inPack ? readyOn : openedOn != nil && openedOn == readyOn ? openedOn : nil }

  var fetching: Bool { using || !(status["busy"] ?? "").isEmpty }
  var fetchLabel: String {
    if free == "downloading" { return game.freeBusy }
    if importProgress != nil || status["folder_state"] == "importing" { return "Copying the Game's Files…" }
    return "Getting the Game's Files…"
  }
  var copyProgress: ByteProgress? {
    if free == "downloading" { return freeDownload }
    return importProgress
  }

  var playsAtOnce: Bool { readyOn == choice && !(choice == .folder && looked != nil) }

  var canPlay: Bool {
    switch choice {
    case .steam: return steam == "found"
    case .folder: return folderState == "ok"
    case .free: return true
    }
  }

  var steamSteps: [(step: InstallStep, state: StepState, progress: ByteProgress?)] {
    let at: Int
    switch steam {
    case "no-engine", "no-glmt": at = 1
    case "no-bottle": at = 2
    case "no-steam": at = 3
    case "absent", "installing": at = 4
    default: at = 5
    }
    let steps = [
      InstallStep(id: 1, title: "Wine, to run Steam for Windows", detail: "126 MB download"),
      InstallStep(id: 2, title: "A Windows environment for Steam", detail: ""),
      InstallStep(id: 3, title: "Steam, from Valve", detail: ""),
      InstallStep(id: 4, title: "\(game.name), in Steam", detail: steam == "absent" ? "You sign in and install it there" : ""),
      InstallStep(id: 5, title: "The game's files, for \(game.name)", detail: ""),
    ]
    return steps.map { step in
      let state: StepState = step.id < at ? .done : step.id == at ? .current : .pending
      let progress = step.id != at ? nil : at == 4 ? (steam == "installing" ? steamDownload : nil) : at == 5 ? copyProgress : fetchProgress
      return (step, state, progress)
    }
  }

  private func progress(_ done: String, _ total: String) -> ByteProgress? {
    guard let done = Int64(status[done] ?? ""), let total = Int64(status[total] ?? ""), total > 0 else { return nil }
    return ByteProgress(done: min(done, total), total: total)
  }

  private var environment: [String: String] { inPack ? PlatformGame.environment() : ProcessInfo.processInfo.environment }
  private var asks: URL? { inPack ? backend : script }
  private var sourceCall: [String] { inPack ? ["source", game.id] : ["source"] }
  private func checkCall(_ folder: String) -> [String] { inPack ? ["check", game.id, "folder", folder] : ["check", "folder", folder] }
  private func useCall(_ source: Source, _ folder: String?) -> [String] {
    if inPack { return ["import", game.id, source == .folder ? folder ?? "" : source.rawValue] }
    return ["use", source.rawValue] + (folder.map { [$0] } ?? [])
  }

  func start() {
    guard !preview else { return }
    refresh()
    guard !inPack else { return }
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.refresh() }
    }
  }

  func refresh() {
    guard !preview, !refreshing, let script = asks else { return }
    refreshing = true
    asked += 1
    let number = asked
    let call = sourceCall, env = environment
    Task {
      let values = Backend.values(await Backend.capture(script: script, arguments: call, environment: env))
      refreshing = false
      guard !values.isEmpty else { return }
      let first = !loaded
      let was = status["source"]
      status = values
      loaded = true
      if let seen = looked?["folder"], values["folder"] == seen, values["source"] == Source.folder.rawValue { looked = nil }
      if first {
        openedOn = readyOn
        if let chosen = Source(rawValue: values["source"] ?? "") { choice = chosen }
      } else if inPack, values["source"] != was, playing == nil, looked == nil, !gettingFromSteam,
                let chosen = Source(rawValue: values["source"] ?? "") {
        choice = chosen
      }
      follow()
      if let from = verdictFrom, number >= from {
        verdictFrom = nil
        if let source = playing, readyOn == source, !gettingFromSteam {
          becomeTheGame()
        }
        playing = nil
      }
    }
  }

  private func follow() {
    if gettingFromSteam, steam == "found", !using {
      use(.steam) { [weak self] in self?.gettingFromSteam = false }
    }
  }

  private func use(_ source: Source, folder: String? = nil, then: @escaping () -> Void = {}) {
    guard !preview, !using, let script = asks else { return }
    problem = nil
    using = true
    let arguments = useCall(source, folder), env = environment
    Task {
      let result = await Backend.run(script: script, arguments: arguments, environment: env)
      using = false
      if result.code != 0 {
        if source != .folder {
          problem = Backend.reason(in: result.output) ?? "The game's files could not be fetched."
        } else if inPack, let refusal = Backend.error(in: result.output) {
          problem = refusal
        }
      }
      then()
      refresh()
      changed()
    }
  }

  func select(_ source: Source) {
    guard playing == nil, !gettingFromSteam, !fetching, !running, !opening else { return }
    choice = source
    problem = nil
    if source == .folder && folder == nil { chooseFolder() }
  }

  func chooseFolder() {
    guard playing == nil, !gettingFromSteam, !fetching, !running, !opening else { return }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.message = "Choose the folder that holds \(game.folderFile)."
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let folder = panel.url else { return }
    look(at: folder.path)
  }

  func look(at folder: String, then: @escaping () -> Void = {}) {
    guard !preview, let script = asks else { return }
    choice = .folder
    problem = nil
    let call = checkCall(folder), env = environment
    Task {
      let result = await Backend.run(script: script, arguments: call, environment: env)
      let lines = Backend.values(result.output)
      if result.code == 0, lines["folder_state"] != nil {
        looked = lines
      } else {
        looked = nil
        problem = Backend.reason(in: result.output) ?? "That folder could not be looked at."
      }
      then()
    }
  }

  func play() {
    guard playing == nil, !gettingFromSteam, !fetching, !running, !opening, canPlay else { return }
    problem = nil
    if playsAtOnce {
      becomeTheGame()
      return
    }
    playing = choice
    use(choice, folder: choice == .folder ? folder : nil) { [weak self] in
      guard let self else { return }
      self.verdictFrom = self.asked + 1
    }
  }

  func install() {
    guard playing == nil, !gettingFromSteam, !fetching, !running, !opening, canPlay else { return }
    problem = nil
    use(choice, folder: choice == .folder ? folder : nil)
  }

  func getFromSteam() {
    guard !preview, fetch == nil, playing == nil, !fetching, !running, !opening, !checkingOld else { return }
    problem = nil
    guard let backend else {
      problem = "Getting \(game.name) from Steam is not in this build yet. Use a folder with \(game.folderFile), or \(game.freeTitle.lowercased())."
      return
    }
    if inPack {
      guard mayUseSteam() else { return }
      startSteamCopy(backend)
      return
    }
    checkingOld = true
    let env = environment
    Task {
      let values = Backend.values(await Backend.capture(script: backend, arguments: ["status"], environment: env))
      steamCopy(backend, after: values)
    }
  }

  private func steamCopy(_ backend: URL, after status: [String: String]) {
    checkingOld = false
    oldThere = OldInstallGate.there(in: status)
    if old.mayMakeSteam(then: { [weak self] in self?.startSteamCopy(backend) }) { startSteamCopy(backend) }
  }

  private func startSteamCopy(_ backend: URL) {
    guard fetch == nil else { return }
    gettingFromSteam = true
    fetchProgress = nil
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = [backend.path, "steam-copy", game.id]
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    fetchLast = nil
    let reader = LineReader { [weak self] line in
      Task { @MainActor in
        guard let self else { return }
        if line.hasPrefix("@progress ") {
          let parts = line.split(separator: " ")
          if parts.count == 3, let done = Int64(parts[1]), let total = Int64(parts[2]), total > 0 {
            self.fetchProgress = ByteProgress(done: min(done, total), total: total)
          }
        } else if line.hasPrefix("@step ") {
          self.fetchProgress = nil
        } else if line.hasPrefix("@error ") {
          self.fetchLast = String(line.dropFirst(7))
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
          self.fetch = nil
          self.fetchProgress = nil
          if code != 0 || cancelled {
            self.gettingFromSteam = false
            if !cancelled && self.fetchLast != "Cancelled" {
              self.problem = self.fetchLast ?? "Getting it from Steam stopped without saying why."
            }
          }
          self.refresh()
        }
      }
    }
    do {
      try process.run()
      fetch = process
    } catch {
      gettingFromSteam = false
      problem = "Getting it from Steam could not be started: \(error.localizedDescription)"
    }
  }

  func cancel() {
    if let fetch {
      Backend.stop(fetch)
    } else {
      gettingFromSteam = false
    }
  }

  private func becomeTheGame() {
    guard !preview else { return }
    if inPack {
      openTheGame()
      return
    }
    if applauncher_is_window() == 0 {
      playing = nil
      problem = "This window was opened by itself, not by \(game.name): there is no game to start from here."
      return
    }
    timer?.invalidate()
    _ = applauncher_play(CommandLine.unsafeArgv)
    playing = nil
    problem = "\(game.name) could not be started: \(String(cString: strerror(errno)))."
    start()
  }

  private func openTheGame() {
    guard let backend, !opening else { return }
    opening = true
    let env = environment
    Task {
      let result = await Backend.run(script: backend, arguments: ["play", game.id], environment: env)
      opening = false
      if result.code != 0 || !result.output.contains("@done") {
        problem = Backend.reason(in: result.output) ?? "\(game.name) could not be started."
      }
      changed()
    }
  }
}
