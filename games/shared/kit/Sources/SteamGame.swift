import SwiftUI

enum GamePhase: Equatable {
  case loading
  case setup
  case working
  case waitingForGame
  case ready
}

enum GameOperation: String {
  case install, repair, uninstall
  case move = "move-ql"
}

enum LaunchProblem: Equatable {
  case failed
  case stalled
  case stuck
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
  var stepIndex: Int { get }
  var progress: ByteProgress? { get }
  var failure: String? { get }
  var operation: GameOperation? { get }

  var sessionRunning: Bool { get }
  var steamSignedIn: Bool { get }
  var gameRunning: Bool { get }
  var gameDownload: ByteProgress? { get }
  var launching: Bool { get }
  var stopping: Bool { get }
  var launchStage: String { get }
  var playError: String? { get }
  var launchProblem: LaunchProblem? { get }

  var retina: Bool { get }
  var displayScaled: Bool { get }
  var resolution: String { get }
  var retinaWaits: Bool { get }
  var steamInBackground: Bool { get }
  var quitSteamWithGame: Bool { get }

  func run(_ operation: GameOperation)
  func cancel()
  func play()
  func showSteam()
  func stopSteam()
  func showLogs()
  func confirmUninstall()
  func set(_ key: String, _ value: String)
}

extension SteamGame {
  var starting: Bool { !launchStage.isEmpty }
}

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

  private var failedStep: Int { model.failure == nil ? 0 : max(model.stepIndex, 1) }

  private func state(of step: InstallStep) -> StepState {
    if model.failure != nil {
      return step.id < failedStep ? .done : step.id == failedStep ? .failed : step.there ? .done : .pending
    }
    guard model.operation != nil else { return step.there ? .done : .pending }
    return step.id < model.stepIndex ? .done : step.id == model.stepIndex ? .current : step.there ? .done : .pending
  }
}

struct GameInstallAction<Game: SteamGame>: View {
  @ObservedObject var model: Game
  var compact = false

  var body: some View {
    if model.operation != nil {
      Button("Cancel") { model.cancel() }
        .secondaryButton(.large, fullWidth: true)
    } else if model.failure != nil {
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

  private var busy: Bool { model.stopping || model.launching || model.starting }

  private var label: String {
    if model.stopping { return "Quitting Steam…" }
    switch model.launchStage {
    case "steam": return "Starting Steam…"
    case "steamupdate": return "Steam Is Updating Itself…"
    case "signin": return model.steamSignedIn ? "Signing In to Steam…" : "Waiting for Your Steam Sign-In…"
    case "steamretry": return "Restarting Steam…"
    case "update": return "Steam Is Updating \(model.gameName)…"
    case "game": return "Starting \(model.gameName)…"
    default: break
    }
    if model.gameRunning { return "\(model.gameName) Is Running" }
    return model.launching ? "Starting…" : "Play"
  }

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

struct RetinaRow<Game: SteamGame>: View {
  @ObservedObject var model: Game
  var note: String? = nil

  var body: some View {
    SettingRow(label: "Retina", value: model.displayScaled ? model.resolution : nil, hint: hint, dimmed: !model.displayScaled) {
      if model.retinaWaits {
        Button("Quit Steam") { model.stopSteam() }
          .secondaryButton()
      }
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
