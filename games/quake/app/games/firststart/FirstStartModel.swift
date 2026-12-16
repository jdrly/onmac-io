// The first start of Quake or Quake II: which game files to play with, getting them, and then
// the game. This is the state of that window and its talk with the game's script.
//
// The game's script (scripts/q1.zsh, scripts/q2.zsh; docs/games/q1.md, "The import"):
//   source                     name=value lines: what is chosen, what is there, what runs and
//                              how far a download or a copy is. Files only.
//   check folder <dir>         looks at a folder and says what it holds, in three lines. It
//                              writes nothing: no choice, no copy.
//   use steam | folder <dir> | free      gets what is missing (the game's free files first,
//                              whichever source), copies, and writes the choice last. It ends
//                              with 0, or with its reason as its last line.
// The shared backend (scripts/qom.zsh), for a game that is not in Steam yet:
//   steam-copy <game>          what it takes to fetch the game from Steam (Wine, the graphics,
//                              a bottle, Steam), then Steam's install page for the game. Its
//                              "@" lines say how far it is.
// The window follows `source` and keeps no second truth of its own, with one exception: a
// folder that was looked at and not played with yet is known only here, because looking at it
// writes nothing. The choice is written when Play is pressed, not before.
//
// Read from the real scripts/q1.zsh on 2026-11-24 and relied on here:
//   - `use` writes the choice last, and with it `ready=1` and `source=<it>` arrive together.
//   - while any `use` fetches the free files, `busy` is set and `free=downloading` has the
//     bytes, also when the source being set up is a folder or Steam's copy.
//   - a folder's sentence is in `folder_message`; other failures are only the command's last line.
//
// When the files are ready and the person has said play, the window's process becomes the game
// (glmt/host/applauncher_handover.h): an exec in place, at once, with the window still open.
//
// In the pack the same three rows are the game's panel, and everything goes through the shared
// backend, which passes it on to the game's script:
//   source <game>              the script's `source`, unchanged
//   check <game> folder <dir>  its `check folder`, unchanged
//   import <game> steam | free | <dir>      its `use`; "@done" or "@error" at the end
//   play <game>                the game's own app, opened: the pack stays what it is
// There the model keeps no timer: the pack asks it to refresh at the pack's own pace (not every
// second beside a running game), and the source the game is ready on is the one "in use".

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
  @Published var playing: Source?          // Play was pressed: once this source is ready, the game starts
  @Published var gettingFromSteam = false  // "Download on Steam" runs: the window shows its steps
  @Published var problem: String?          // something that failed and has no row of its own
  @Published private(set) var using = false   // a `use` runs
  @Published private(set) var looked: [String: String]?   // a folder that was looked at: check's three lines
  @Published private(set) var fetchProgress: ByteProgress?   // the running steam-copy's download, where it measures one
  @Published private(set) var opening = false   // in the pack: the game's app is being opened
  @Published var running = false           // in the pack: the game runs (the pack says so), and nothing of its files may change
  var changed: () -> Void = {}             // in the pack: something was written or started, the pack's status is old
  var mayUseSteam: () -> Bool = { true }   // in the pack: its window may have a question to ask before a Steam is made
  // In the game's own window: the question about a QL on Mac 0.1.0 install, before Download on
  // Steam makes a second Steam (kit: OldInstall.swift). The backend is asked when the button is
  // pressed; until then nothing is known and nothing is asked.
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
  private var asked = 0                    // how many statuses have been asked for
  private var verdictFrom: Int?            // Play's `use` has ended: the first status asked for after that decides
  private var openedOn: Source?            // the source the game was ready on when this window opened
  private var fetch: Process?
  private var fetchLast: String?           // the running steam-copy's "@error" line

  // `script` is the game's script, `backend` the shared one (for "Download on Steam").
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

  // The game's panel in the pack: `backend` is the shared backend, and all of it goes through that.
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

  // A fixed state, for the renders: no script, no timer. `openedOn` is the source the game
  // already ran on when the window was opened again.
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

  // MARK: What the window asks

  // found, installing, absent, no-steam, no-bottle, no-glmt, no-engine
  var steam: String { status["steam"] ?? "absent" }
  var steamDownload: ByteProgress? { progress("steam_bytes", "steam_total") }
  var steamMessage: String { status["steam_message"] ?? "" }   // why a copy of Steam's files failed
  // the folder: the one just looked at, else the one the script has from an earlier Play
  private var folderLines: [String: String] { looked ?? status }
  var folder: String? { folderLines["folder"].flatMap { $0.isEmpty ? nil : $0 } }
  // ok, missing, importing, none
  var folderState: String { folderLines["folder_state"] ?? "none" }
  var folderMessage: String { folderLines["folder_message"] ?? "" }
  var importProgress: ByteProgress? { progress("import_bytes", "import_total") }
  // ready, downloading, failed, absent
  var free: String { status["free"] ?? "absent" }
  var freeDownload: ByteProgress? { progress("free_bytes", "free_total") }
  var freeMessage: String { status["free_message"] ?? "" }

  // the source the game can start on as things are
  var readyOn: Source? { status["ready"] == "1" ? Source(rawValue: status["source"] ?? "") : nil }
  // the source the game already ran on when the window was opened again, while it still does.
  // A source made ready in this window is not "in use": it has not been played yet.
  // (In the pack the panel is the installed game's: what it is ready on is what it runs on.)
  var inUse: Source? { inPack ? readyOn : openedOn != nil && openedOn == readyOn ? openedOn : nil }

  // the script is fetching or copying: Play's place says so
  var fetching: Bool { using || !(status["busy"] ?? "").isEmpty }
  var fetchLabel: String {
    if free == "downloading" { return game.freeBusy }
    if importProgress != nil || status["folder_state"] == "importing" { return "Copying the Game's Files…" }
    return "Getting the Game's Files…"
  }
  var copyProgress: ByteProgress? {
    if free == "downloading" { return freeDownload }
    return importProgress   // a folder's file or Steam's being copied
  }

  // Play would start the game as it is, without fetching or copying anything first
  var playsAtOnce: Bool { readyOn == choice && !(choice == .folder && looked != nil) }

  // Play has something to play with, or to fetch by itself: only a folder has to be right first
  var canPlay: Bool {
    switch choice {
    case .steam: return steam == "found"
    case .folder: return folderState == "ok"
    case .free: return true
    }
  }

  // The steps of "Download on Steam", from how far `source` says Steam is
  var steamSteps: [(step: InstallStep, state: StepState, progress: ByteProgress?)] {
    let at: Int
    switch steam {
    case "no-engine", "no-glmt": at = 1
    case "no-bottle": at = 2
    case "no-steam": at = 3
    case "absent", "installing": at = 4
    default: at = 5   // found: the game's files are being copied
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
      // the backend's own download (Wine), Steam's download of the game, then the copy
      // (Steam's counters are only its download's while it installs: Quake II's script prints
      // the game's size all the time)
      let progress = step.id != at ? nil : at == 4 ? (steam == "installing" ? steamDownload : nil) : at == 5 ? copyProgress : fetchProgress
      return (step, state, progress)
    }
  }

  private func progress(_ done: String, _ total: String) -> ByteProgress? {
    guard let done = Int64(status[done] ?? ""), let total = Int64(status[total] ?? ""), total > 0 else { return nil }
    return ByteProgress(done: min(done, total), total: total)
  }

  // MARK: The script

  // Which program is asked, and how: the game's script in its bundle, the shared backend in the pack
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
    guard !inPack else { return }   // the pack asks again at its own pace
    // every second: the window is all there is on screen, and a download's bar should move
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
      // a folder that was looked at is the script's own once a Play has taken it
      if let seen = looked?["folder"], values["folder"] == seen, values["source"] == Source.folder.rawValue { looked = nil }
      if first {
        // at its opening the window stands on what is chosen already, and remembers it as in use
        openedOn = readyOn
        if let chosen = Source(rawValue: values["source"] ?? "") { choice = chosen }
      } else if inPack, values["source"] != was, playing == nil, looked == nil, !gettingFromSteam,
                let chosen = Source(rawValue: values["source"] ?? "") {
        // in the pack the game's source can change from outside the panel (an install of the
        // pack's gave it its free data): the panel stands on it then, unless the person is at it
        choice = chosen
      }
      follow()
      // Play's fetching has ended and this status was asked for after it: the source is the
      // game's now and the game starts, or its row or the line under Play says why not, and
      // Play is back. (A status from before says nothing: a folder chosen anew may still show
      // the old one as ready.)
      if let from = verdictFrom, number >= from {
        verdictFrom = nil
        if let source = playing, readyOn == source, !gettingFromSteam {
          becomeTheGame()
        }
        playing = nil
      }
    }
  }

  // What a new status means for what was asked for
  private func follow() {
    if gettingFromSteam, steam == "found", !using {
      // Steam has the game: its files are the last step, and with them the choice is made
      use(.steam) { [weak self] in self?.gettingFromSteam = false }
    }
  }

  // `use <source>`: fetches what is missing and writes the choice. How far it is shows through
  // `source`; how it ended is its exit code, with its last line as the reason.
  private func use(_ source: Source, folder: String? = nil, then: @escaping () -> Void = {}) {
    guard !preview, !using, let script = asks else { return }
    problem = nil
    using = true
    let arguments = useCall(source, folder), env = environment
    Task {
      let result = await Backend.run(script: script, arguments: arguments, environment: env)
      using = false
      // a folder's failure has its sentence in its row; any other reason goes under the button.
      // (The shared backend's own refusals, "Quit Quake first.", are no folder's: under the button.)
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

  // MARK: What the person does

  func select(_ source: Source) {
    guard playing == nil, !gettingFromSteam, !fetching, !running, !opening else { return }
    choice = source
    problem = nil
    if source == .folder && folder == nil { chooseFolder() }
  }

  // Choose…: the folder is looked at, and the row says what it holds. Nothing is written: the
  // choice, and the copy, wait for Play.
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

  // Play: if the chosen source is the game's already, this process becomes the game now.
  // Otherwise the source is made the game's first, and the game starts when it is ready.
  func play() {
    guard playing == nil, !gettingFromSteam, !fetching, !running, !opening, canPlay else { return }
    problem = nil
    // (a folder that was just looked at is not the one the game has, whatever the status says)
    if playsAtOnce {
      becomeTheGame()
      return
    }
    playing = choice
    use(choice, folder: choice == .folder ? folder : nil) { [weak self] in
      // it has ended: a status asked for from now on says ready (and the game starts), or not
      guard let self else { return }
      self.verdictFrom = self.asked + 1
    }
  }

  // In the pack, for a game that is not there yet: the chosen source is made the game's, and no
  // more. The game then has its stage with Play.
  func install() {
    guard playing == nil, !gettingFromSteam, !fetching, !running, !opening, canPlay else { return }
    problem = nil
    use(choice, folder: choice == .folder ? folder : nil)
  }

  // Download on Steam: the shared backend installs what the fetching takes (Wine, the graphics,
  // a bottle, Steam) and opens Steam's install page for the game; the person signs in and
  // installs it there. The window follows through `source`, and when Steam has the game its
  // files are copied (the last step) and the choices come back with Steam's copy found.
  func getFromSteam() {
    guard !preview, fetch == nil, playing == nil, !fetching, !running, !opening, !checkingOld else { return }
    problem = nil
    guard let backend else {
      problem = "Getting \(game.name) from Steam is not in this build yet. Use a folder with \(game.folderFile), or \(game.freeTitle.lowercased())."
      return
    }
    if inPack {
      // the pack's window asks, once for all its games
      guard mayUseSteam() else { return }
      startSteamCopy(backend)
      return
    }
    // This makes a Steam. If QL on Mac 0.1.0 has one of its own and nothing is shared yet (the
    // backend knows), the question comes first, and this goes on after "Start with a New Steam".
    checkingOld = true
    let env = environment
    Task {
      let values = Backend.values(await Backend.capture(script: backend, arguments: ["status"], environment: env))
      steamCopy(backend, after: values)
    }
  }

  // The backend has answered: the question first where it is due, else the download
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
    // its lines are read as they come (a full pipe would stop it)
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
      // a moment for the last lines to arrive from the pipe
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

  // The hand-over. It does not return when it works: the process is the game from here on.
  // Never close or hide the window first: an app that ends with its last window would be gone
  // before the exec.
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
    // still here: the exec failed
    playing = nil
    problem = "\(game.name) could not be started: \(String(cString: strerror(errno)))."
    start()
  }

  // In the pack: the game's own app is opened by the backend (through Launch Services, so that
  // macOS takes it for a game), and the pack stays open beside it.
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
