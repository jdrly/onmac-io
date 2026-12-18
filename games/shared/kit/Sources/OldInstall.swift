import AppKit
import SwiftUI

@MainActor
final class OldInstallGate: ObservableObject {
  enum Way { case update, newSteam }
  enum Answer { case notNow, newSteam }

  @Published var way: Way = .update
  @Published private(set) var answer: Answer?
  @Published private(set) var problem: String?
  var thereNow: () -> Bool = { false }
  var open: () -> Bool = { OldInstall.open() }
  private var waiting: (() -> Void)?

  var there: Bool { thereNow() }
  var isOpen: Bool { there && answer == nil }
  var wouldAsk: Bool { there && answer != .newSteam }
  var somethingWaits: Bool { waiting != nil }

  nonisolated static func there(in status: [String: String]) -> Bool { status["old_ql"] == "yes" && status["bottle"] != "ok" }

  func mayMakeSteam(then: (() -> Void)? = nil) -> Bool {
    guard wouldAsk else { return true }
    waiting = then
    problem = nil
    answer = nil
    return false
  }

  func openOldApp() {
    problem = open() ? nil : "\(OldInstall.appName) was not found on this Mac. Open it from where you keep it."
  }

  func startWithNewSteam() {
    let go = waiting
    waiting = nil
    problem = nil
    answer = .newSteam
    go?()
  }

  func notNow() {
    waiting = nil
    problem = nil
    answer = .notNow
  }
}

enum OldInstall {
  static let appName = "QL on Mac"
  static let bundleID = "cz.jandrly.qlonmac"
  static let heading = "QL on Mac already has Steam and Quake Live"
  static let updateTitle = "Update QL on Mac first"
  static func updateDetail(_ sharedBy: String) -> String {
    "Its update moves Steam and Quake Live to where \(sharedBy) share them. You stay signed in, and Quake Live is not downloaded again."
  }
  static let newSteamTitle = "Go on with a new Steam"
  static let newSteamDetail = "You sign in to Steam again here. QL on Mac keeps its own Steam and Quake Live, apart from these."

  @MainActor static func open() -> Bool {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    return true
  }
}

struct OldInstallWays: View {
  @ObservedObject var gate: OldInstallGate
  var sharedBy = "all four games"
  var fill: Color? = nil

  var body: some View {
    Panel(fill: fill) {
      ChoiceRow(title: OldInstall.updateTitle, detail: OldInstall.updateDetail(sharedBy), roomy: true,
                selected: gate.way == .update, select: { gate.way = .update }) {}
      ChoiceRow(title: OldInstall.newSteamTitle, detail: OldInstall.newSteamDetail, roomy: true,
                selected: gate.way == .newSteam, select: { gate.way = .newSteam }) {}
    }
  }
}

struct OldInstallActions: View {
  @ObservedObject var gate: OldInstallGate
  var compact = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if gate.way == .update {
        PrimaryButton(title: "Open \(OldInstall.appName)", icon: .external) { gate.openOldApp() }
          .keyboardShortcut(.defaultAction)
      } else {
        PrimaryButton(title: "Start with a New Steam", icon: compact ? nil : .chevronRight, compact: compact) { gate.startWithNewSteam() }
          .keyboardShortcut(.defaultAction)
      }
      Button("Not Now") { gate.notNow() }
        .secondaryButton(.large, fullWidth: true)
      if let problem = gate.problem {
        ProblemLine(message: problem)
      }
    }
  }
}

struct OldInstallColumn: View {
  @ObservedObject var gate: OldInstallGate
  var sharedBy = "the Quake games"
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(OldInstall.heading)
        .kitText(18, .semibold, line: 23)
        .foregroundStyle(theme.fg)
        .fixedSize(horizontal: false, vertical: true)
      OldInstallWays(gate: gate, sharedBy: sharedBy)
      OldInstallActions(gate: gate)
    }
  }
}
