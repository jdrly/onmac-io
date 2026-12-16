// The first-start window of Quake and Quake II on the launcher kit: "Play with" and its three
// sources, the one main action under them, and while the game is fetched from Steam the steps
// of that in the choices' place.
//
// The frames are "4 · Quake" and "4 · Quake II" in the design file (not published).

import SwiftUI

struct FirstStartWindow: View {
  @ObservedObject var model: FirstStartModel

  var body: some View {
    LauncherWindow(art: model.game.header) {
      if model.old.isOpen {
        // QL on Mac 0.1.0 has a Steam of its own: which way to go, before Download on Steam makes another
        OldInstallColumn(gate: model.old)
      } else if model.gettingFromSteam {
        FirstStartFetching(model: model)
      } else {
        FirstStartChoices(model: model)
      }
      FirstStartFooter(game: model.game)
    }
    .theme(model.game.theme)
  }
}

// MARK: - The choices

struct FirstStartChoices: View {
  @ObservedObject var model: FirstStartModel
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 8) {
        Text("Play with").kitText(12, .semibold).foregroundStyle(theme.fg3)
        Panel {
          FirstStartRows(model: model)
        }
      }
      FirstStartAction(model: model)
    }
  }
}

// The three sources, as rows for a panel: the first-start window's, and the game's stage in the pack
struct FirstStartRows: View {
  @ObservedObject var model: FirstStartModel
  @Environment(\.theme) private var theme

  var body: some View {
    steamRow
    folderRow
    freeRow
  }

  private var game: NativeGame { model.game }

  // Steam's copy: found, being downloaded by Steam, or not there yet
  private var steamRow: some View {
    ChoiceRow(title: game.steamTitle, detail: model.steamMessage.isEmpty ? steamDetail : model.steamMessage, problem: !model.steamMessage.isEmpty,
              selected: model.choice == .steam, select: { model.select(.steam) }) {
      if model.inUse == .steam {
        ChoiceMark(text: "In use")
      } else if model.steam == "found" {
        ChoiceMark(text: "Found")
      } else if model.steam == "installing", let download = model.steamDownload {
        Text("\(megabytes(download.done)) of \(megabytes(download.total)) MB")
          .kitText(12, .medium).foregroundStyle(theme.fg2).monospacedDigit()
      }
    }
  }

  private var steamDetail: String {
    switch model.steam {
    case "found": return game.steamDetail
    case "installing": return "Steam is downloading it."
    default: return "Not in Steam yet. Steam opens for you to sign in and install it."
    }
  }

  // A folder of one's own: where it is, whether the file is in it, and Choose…
  private var folderRow: some View {
    ChoiceRow(title: game.folderTitle, detail: folderDetail, problem: model.folderState == "missing", path: model.folder,
              selected: model.choice == .folder, select: { model.select(.folder) }) {
      if model.inUse == .folder { ChoiceMark(text: "In use") }
      Button("Choose…") { model.chooseFolder() }.secondaryButton(.small)
    }
  }

  private var folderDetail: String {
    switch model.folderState {
    case "ok": return "\(game.folderFile) found."
    case "importing": return "Being copied…"
    case "missing": return model.folderMessage.isEmpty ? "No \(game.folderFile) in that folder." : model.folderMessage
    default: return "From a CD, GOG or another computer."
    }
  }

  // The free version: there, or downloaded by Play; a failed download says so and can be tried again
  private var freeRow: some View {
    ChoiceRow(title: game.freeTitle, detail: model.free == "failed" && !model.freeMessage.isEmpty ? model.freeMessage : game.freeDetail,
              problem: model.free == "failed", selected: model.choice == .free, select: { model.select(.free) }) {
      if model.inUse == .free {
        ChoiceMark(text: "In use")
      } else if model.free == "failed" {
        Button("Try Again") {
          model.select(.free)
          model.play()
        }
        .secondaryButton(.small)
      }
    }
  }
}

// The one main action: Play, or Download on Steam while Steam's copy is chosen and not there.
// While the script fetches or copies (after Play, or after a folder was chosen), its place
// says what, with the amount where one is measured.
struct FirstStartAction: View {
  @ObservedObject var model: FirstStartModel

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if model.fetching || model.playing != nil {
        BusyStatus(label: model.fetchLabel)
        if let progress = model.copyProgress {
          ProgressAmount(done: progress.done, total: progress.total)
        }
      } else if model.choice == .steam && model.steam != "found" {
        PrimaryButton(title: "Download on Steam", icon: .download) { model.getFromSteam() }
          .keyboardShortcut(.defaultAction)
          .disabled(model.checkingOld)
      } else {
        PrimaryButton(title: "Play", icon: .play) { model.play() }
          .keyboardShortcut(.defaultAction)
          .disabled(!model.canPlay)
      }
      if let problem = model.problem {
        ProblemLine(message: problem)
      }
    }
  }
}

// MARK: - Getting it from Steam

struct FirstStartFetching: View {
  @ObservedObject var model: FirstStartModel

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Panel {
        ForEach(model.steamSteps, id: \.step.id) { entry in
          StepRow(title: entry.step.title, detail: entry.step.detail, state: entry.state,
                  progress: entry.progress.map { (done: $0.done, total: $0.total) })
        }
      }
      Button("Cancel") { model.cancel() }
        .secondaryButton(.large, fullWidth: true)
    }
  }
}

// MARK: - The footer

// How to get this window back, and that the app is unofficial
struct FirstStartFooter: View {
  let game: NativeGame
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text("Hold Option while opening \(game.name) to choose again.")
        .kitText(11, .medium)
        .foregroundStyle(theme.fg2)
      Text(game.unofficial)
        .kitText(11, line: 15)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
