// A QL on Mac 0.1.0 install on this Mac: it has Steam, with its login, and Quake Live in a
// bottle of its own, and nothing is in the shared folder yet. Anything in any of the apps that
// would now make a second Steam says so first and offers two ways (docs/platform.md): update QL
// on Mac, whose update moves Steam and Quake Live to where the games share them, or start with
// a new Steam and sign in again. No app but QL on Mac itself ever moves or uses that bottle.
//
// One place for all windows: the gate (what was asked, what waits behind the question) and its
// views (the two rows, the buttons, and both with the heading for a launcher's window). The
// frame is "5 · Quakes on Mac — QL on Mac 0.1.0 found" in the design file (not published); the other
// windows show the same in their own width.

import AppKit
import SwiftUI

// The question, for one run of an app. Nothing of it is stored: it stops being asked by itself
// once QL on Mac has moved its bottle, or once a Steam of the shared folder is there.
@MainActor
final class OldInstallGate: ObservableObject {
  enum Way { case update, newSteam }
  enum Answer { case notNow, newSteam }

  @Published var way: Way = .update              // the row that is chosen
  @Published private(set) var answer: Answer?    // what the person said; nil while it is open
  @Published private(set) var problem: String?
  // What the window's model hands in: whether such an install is there and no bottle is shared
  // yet (the backend's status says), and how QL on Mac is opened (a test puts its own here:
  // nothing opens).
  var thereNow: () -> Bool = { false }
  var open: () -> Bool = { OldInstall.open() }
  private var waiting: (() -> Void)?             // what was asked for, behind the question

  var there: Bool { thereNow() }
  // the question is to be shown
  var isOpen: Bool { there && answer == nil }
  // something that makes a Steam would be asked about first, also after "Not Now"
  var wouldAsk: Bool { there && answer != .newSteam }
  var somethingWaits: Bool { waiting != nil }

  // The backend's word for it, from its status
  nonisolated static func there(in status: [String: String]) -> Bool { status["old_ql"] == "yes" && status["bottle"] != "ok" }

  // Something is about to make a Steam in the shared folder. True: go ahead. False: the question
  // is open (again, if it was put off), and `then` runs if the answer is a new Steam.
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

  // "Start with a New Steam": a new Steam it is, and what waited behind the question goes on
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

  // Opens QL on Mac, where the person updates it. False when macOS knows no such app.
  @MainActor static func open() -> Bool {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    return true
  }
}

// The two ways, as the rows of one panel
struct OldInstallWays: View {
  @ObservedObject var gate: OldInstallGate
  var sharedBy = "all four games"   // who shares the folder: the pack says all four games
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

// The main action for the chosen way, and "Not Now" under it
struct OldInstallActions: View {
  @ObservedObject var gate: OldInstallGate
  var compact = false   // in the pack's narrow column: the long label a size smaller, without its icon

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

// The whole question for a launcher's window (one column): the heading, the two ways, the buttons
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
