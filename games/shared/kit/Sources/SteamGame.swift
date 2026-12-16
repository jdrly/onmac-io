// A game that Steam installs and starts inside the Wine bottle (Quake Live, Quake 4): what its
// model has to tell a window, and the pieces of a window that are the same for each of them.
// The install's steps and its button, the wait for Steam's download, Play with the stages of a
// start, the Retina and Steam settings, the rare actions. A game's folder adds its own art and
// its own settings and puts the pieces together, as its window and as its stage in the pack.

import SwiftUI

// What the window is showing
enum GamePhase: Equatable {
  case loading          // the first status has not come back yet
  case setup            // nothing, or not everything, is installed
  case working          // install or repair runs, or has just failed
  case waitingForGame   // Steam is in; the game is not downloaded yet
  case ready
}

enum GameOperation: String {
  case install, repair, uninstall
  // QL on Mac's own: its 0.1.0 install (Steam, the login, Quake Live) moved to the shared folder
  case move = "move-ql"
}

// A start of the game that did not get there
enum LaunchProblem: Equatable {
  case failed    // the session ended before the game came
  case stalled   // Steam runs, and after minutes there is still no game
  case stuck     // Steam did not come up, at its second start either: the backend ended the session
}

struct ByteProgress: Equatable {
  let done: Int64
  let total: Int64
}

@MainActor
protocol SteamGame: ObservableObject {
  var gameName: String { get }

  var phase: GamePhase { get }
  var steps: [InstallStep] { get }
  var stepIndex: Int { get }               // the step the backend is at, from 1; 0 before the first
  var progress: ByteProgress? { get }      // the running step's download, where one is measured
  var failure: String? { get }             // why the last install or repair ended
  var operation: GameOperation? { get }

  var sessionRunning: Bool { get }         // Steam's Wine session
  var steamSignedIn: Bool { get }          // Steam has a login it uses by itself
  var gameRunning: Bool { get }
  var gameDownload: ByteProgress? { get }  // Steam's download of the game
  var launching: Bool { get }              // Play or Open Steam was pressed and has not answered yet
  var stopping: Bool { get }               // Steam is being quit
  var launchStage: String { get }          // steam, steamupdate, signin, steamretry, update, game; empty when no start is under way
  var playError: String? { get }
  var launchProblem: LaunchProblem? { get }

  var retina: Bool { get }
  var displayScaled: Bool { get }          // the display is one macOS scales: without that, Retina changes nothing
  var resolution: String { get }           // the size the game starts at with the setting as it is
  var retinaWaits: Bool { get }            // the setting differs from what the running session started with
  var steamInBackground: Bool { get }
  var quitSteamWithGame: Bool { get }

  func run(_ operation: GameOperation)
  func cancel()
  func play()
  func showSteam()
  func stopSteam()
  func showLogs()
  func confirmUninstall()
  func set(_ key: String, _ value: String)   // retina, steambg, quitsteam: on or off; and the game's own keys
}

extension SteamGame {
  var starting: Bool { !launchStage.isEmpty }
}

// MARK: - Install

struct GameInstall<Game: SteamGame>: View {
  @ObservedObject var model: Game

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      GameInstallSteps(model: model)
      GameInstallAction(model: model)
    }
  }
}

struct GameInstallSteps<Game: SteamGame>: View {
  @ObservedObject var model: Game
  var fill: Color? = nil

  var body: some View {
    Panel(fill: fill) {
      ForEach(model.steps) { step in
        StepRow(title: step.title, detail: step.detail, state: state(of: step),
                progress: step.id == model.stepIndex ? model.progress.map { (done: $0.done, total: $0.total) } : nil,
                failure: step.id == failedStep ? model.failure : nil)
      }
    }
  }

  // a failure shows at the step that was running; before any step, at the first
  private var failedStep: Int { model.failure == nil ? 0 : max(model.stepIndex, 1) }

  private func state(of step: InstallStep) -> StepState {
    if model.failure != nil {
      return step.id < failedStep ? .done : step.id == failedStep ? .failed : step.there ? .done : .pending
    }
    // what is already on this Mac (another game's app put it there) is done before Install is pressed
    guard model.operation != nil else { return step.there ? .done : .pending }
    return step.id < model.stepIndex ? .done : step.id == model.stepIndex ? .current : step.there ? .done : .pending
  }
}

// Download on Steam (the install: what Steam needs first, then Steam's page for the game); while
// it runs, Cancel; after a failure, Try Again and the logs
struct GameInstallAction<Game: SteamGame>: View {
  @ObservedObject var model: Game
  var compact = false   // in the pack's stage

  var body: some View {
    if model.operation != nil {
      Button("Cancel") { model.cancel() }
        .secondaryButton(.large, fullWidth: true)
    } else if model.failure != nil {
      // side by side where there is room for both, else one under the other
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) {
          retry
          Button("Show Logs") { model.showLogs() }.secondaryButton(.tall)
        }
        VStack(spacing: 12) {
          retry
          Button("Show Logs") { model.showLogs() }.secondaryButton(.large, fullWidth: true)
        }
      }
    } else {
      PrimaryButton(title: "Download on Steam", icon: .download, compact: compact) { model.run(.install) }
        .keyboardShortcut(.defaultAction)
    }
  }

  private var retry: some View {
    PrimaryButton(title: "Try Again", icon: .retry) { model.run(.install) }
  }
}

// MARK: - Waiting for Steam's download

struct GameWaiting<Game: SteamGame>: View {
  @ObservedObject var model: Game

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      GameWaitingStatus(model: model)
      GameWaitingAction(model: model)
    }
  }
}

struct GameWaitingStatus<Game: SteamGame>: View {
  @ObservedObject var model: Game
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Sign in to Steam and install \(model.gameName)")
        .kitText(15, .semibold)
        .foregroundStyle(theme.fg)
      if let download = model.gameDownload {
        ProgressAmount(done: download.done, total: download.total)
      }
      if let error = model.playError {
        ProblemLine(message: error)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// The same in the pack's stage: on the stage's right, as one panel
struct GameStageWaiting<Game: SteamGame>: View {
  @ObservedObject var model: Game
  var fill: Color? = nil

  var body: some View {
    Panel(fill: fill) {
      GameWaitingStatus(model: model)
        .padding(14)
    }
  }
}

struct GameWaitingAction<Game: SteamGame>: View {
  @ObservedObject var model: Game

  var body: some View {
    if model.stopping {
      BusyStatus(label: "Quitting Steam…")
    } else {
      PrimaryButton(title: model.sessionRunning ? "Show Steam" : "Open Steam", icon: .window) { model.showSteam() }
        .disabled(model.launching)
    }
  }
}

// MARK: - Play

// The main action and what belongs to it: while a start is under way the button's place says
// how far it is (with Steam in the background there is nothing else to see for the half
// minute Steam takes to come up and sign in), then that the game runs. Under it, what the
// person has to do or what went wrong. `beside` stands to the button's right (the pack puts
// the game's menu there).
struct GamePlay<Game: SteamGame, Beside: View>: View {
  @ObservedObject var model: Game
  @ViewBuilder let beside: () -> Beside

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 8) {
        if busy {
          BusyStatus(label: label, stage: stage)
        } else if model.gameRunning {
          BusyStatus(label: label, mark: .dot)
        } else if model.launchProblem == .stuck && model.playError == nil {
          // Steam did not come up twice: the same start once more is the way on
          PrimaryButton(title: "Try Again", icon: .retry) { model.play() }
            .keyboardShortcut(.defaultAction)
        } else {
          PrimaryButton(title: "Play", icon: .play) { model.play() }
            .keyboardShortcut(.defaultAction)
        }
        beside()
      }
      if model.launchStage == "update", let download = model.gameDownload {
        ProgressAmount(done: download.done, total: download.total)
      } else if model.launchStage == "signin" && !model.steamSignedIn {
        HintLine(text: "Sign in to Steam in its window. The game starts after that.")
      }
      if let error = model.playError {
        ProblemLine(message: error)
      } else if let problem = model.launchProblem {
        switch problem {
        case .failed:
          ProblemLine(message: "Steam quit before \(model.gameName) started.") {
            Button("Show Logs") { model.showLogs() }.secondaryButton()
          }
        case .stalled:
          ProblemLine(message: "\(model.gameName) hasn't started. Steam may be waiting for you.") {
            Button("Show Steam") { model.showSteam() }.secondaryButton()
          }
        case .stuck:
          ProblemLine(message: "Steam didn't come up, twice in a row. It was quit.") {
            Button("Show Logs") { model.showLogs() }.secondaryButton()
          }
        }
      }
    }
  }

  // Play is on its way: the command runs, or Steam is somewhere between starting and the game
  private var busy: Bool { model.stopping || model.launching || model.starting }

  private var label: String {
    if model.stopping { return "Quitting Steam…" }
    switch model.launchStage {
    case "steam": return "Starting Steam…"
    case "steamupdate": return "Steam Is Updating Itself…"
    case "signin": return model.steamSignedIn ? "Signing In to Steam…" : "Waiting for Your Steam Sign-In…"
    // Steam did not come up and was started a second time (the backend does that once)
    case "steamretry": return "Restarting Steam…"
    case "update": return "Steam Is Updating \(model.gameName)…"
    case "game": return "Starting \(model.gameName)…"
    default: break
    }
    if model.gameRunning { return "\(model.gameName) Is Running" }
    return model.launching ? "Starting…" : "Play"
  }

  // The backend's stages on the design's three marks: Steam comes up, Steam signs in,
  // the game comes. Quitting Steam is not a start and shows none.
  private var stage: Int? {
    if model.stopping { return nil }
    switch model.launchStage {
    case "signin": return 2
    case "update", "game": return 3
    default: return 1
    }
  }
}

extension GamePlay where Beside == EmptyView {
  init(model: Game) {
    self.init(model: model) { EmptyView() }
  }
}

// MARK: - Settings every Steam game has

struct RetinaRow<Game: SteamGame>: View {
  @ObservedObject var model: Game
  var note: String? = nil   // what else the setting applies to, in a window of several games

  var body: some View {
    SettingRow(label: "Retina", value: model.displayScaled ? model.resolution : nil, hint: hint, dimmed: !model.displayScaled) {
      if model.retinaWaits {
        Button("Quit Steam") { model.stopSteam() }
          .secondaryButton()
      }
      // on a display macOS does not scale the setting changes nothing: the switch shows off
      Toggle("Retina", isOn: Binding(get: { model.displayScaled && model.retina }, set: { model.set("retina", $0 ? "on" : "off") }))
        .toggleStyle(KitToggleStyle())
        .labelsHidden()
        .disabled(!model.displayScaled)
    }
  }

  private var hint: String? {
    if !model.displayScaled { return "This display has no Retina mode." }
    if model.retinaWaits { return "Applies after Steam quits." }
    return note
  }
}

// The two settings about Steam. The first shows, and counts, only once Steam remembers a
// login: before that its window has to show so that the person can sign in.
struct SteamRows<Game: SteamGame>: View {
  @ObservedObject var model: Game

  var body: some View {
    if model.steamSignedIn {
      ToggleRow(label: "Steam in the background",
                isOn: Binding(get: { model.steamInBackground }, set: { model.set("steambg", $0 ? "on" : "off") }))
    }
    ToggleRow(label: "Quit Steam with the game",
              isOn: Binding(get: { model.quitSteamWithGame }, set: { model.set("quitsteam", $0 ? "on" : "off") }))
  }
}

// MARK: - More

// The rare actions of a Steam game, for its window's More button and its menu in the pack
@MainActor
func steamGameMenu<Game: SteamGame>(_ model: Game) -> [KitMenuItem] {
  var items = [KitMenuItem(title: model.sessionRunning ? "Show Steam" : "Open Steam") { model.showSteam() }]
  if model.sessionRunning {
    items.append(KitMenuItem(title: "Quit Steam", enabled: !model.stopping) { model.stopSteam() })
  }
  items.append(KitMenuItem(title: "Show Logs") { model.showLogs() })
  items.append(.divider)
  items.append(KitMenuItem(title: "Repair", enabled: !model.sessionRunning) { model.run(.repair) })
  items.append(KitMenuItem(title: "Uninstall…") { model.confirmUninstall() })
  return items
}
