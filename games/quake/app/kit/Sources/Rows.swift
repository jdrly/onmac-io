// What the launchers' windows are laid out with: a panel of rows, the three kinds of row, and
// the two lines of text that go with a main action. From the frames of the design file (not published).

import SwiftUI

// A group of rows on one raised surface, a hairline between two rows. Rows that are not there
// leave no line behind.
struct Panel<Content: View>: View {
  var fill: Color? = nil      // the theme's raised background; a panel on a raised stage takes bg
  @ViewBuilder let content: () -> Content
  @Environment(\.theme) private var theme

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: Tokens.radiusPanel, style: .continuous)
    VStack(spacing: 0) {
      Group(subviews: content()) { rows in
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          if index > 0 { Rectangle().fill(theme.border).frame(height: 1) }
          row
        }
      }
    }
    .background(shape.fill(fill ?? theme.bgRaised))
    .clipShape(shape)
    .overlay(shape.strokeBorder(theme.border, lineWidth: 1))
  }
}

// One setting: its name and, quieter, its current value on the left, the control on the right,
// and a line under the name only where the control alone cannot say it. `dimmed` is a setting
// that cannot be changed here; its hint says why.
struct SettingRow<Control: View>: View {
  let label: String
  var value: String? = nil
  var hint: String? = nil
  var problem: String? = nil   // why the setting could not be changed: it takes the hint's place
  var dimmed = false
  @ViewBuilder let control: () -> Control
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 8) {
          Text(label).kitText(14, .medium).foregroundStyle(dimmed ? theme.fg3 : theme.fg)
          if let value {
            Text(value).kitText(14).foregroundStyle(theme.fg3).monospacedDigit()
          }
        }
        // the name and its value are never cut: a row that is too narrow for them and its
        // control asks its panel for more room instead
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        if let problem {
          Text(problem).kitText(12, line: 16).foregroundStyle(theme.danger).fixedSize(horizontal: false, vertical: true)
        } else if let hint {
          Text(hint).kitText(12, line: 16).foregroundStyle(theme.fg3).fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      // a control keeps its size: the text beside it wraps before the control gives way
      HStack(spacing: 10) { control() }.fixedSize()
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
  }
}

// A setting that is a switch and nothing else
struct ToggleRow: View {
  let label: String
  var value: String? = nil
  var hint: String? = nil
  var problem: String? = nil
  @Binding var isOn: Bool

  var body: some View {
    SettingRow(label: label, value: value, hint: hint, problem: problem) {
      Toggle(label, isOn: $isOn).toggleStyle(KitToggleStyle()).labelsHidden()
    }
  }
}

// One step of an install
struct InstallStep: Identifiable, Equatable {
  let id: Int
  let title: String
  let detail: String
  var there = false   // already on this Mac before Install is pressed (another game's app put it there)
}

// A step in a list: its marker, its name, and under the name what it will do, how far it is,
// or why it failed.
struct StepRow: View {
  let title: String
  var detail = ""
  let state: StepState
  var progress: (done: Int64, total: Int64)? = nil
  var failure: String? = nil
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Marker(state: state)
      VStack(alignment: .leading, spacing: 5) {
        Text(title)
          .kitText(14, .medium)
          .foregroundStyle(state == .pending ? theme.fg2 : theme.fg)
          .lineLimit(1)
        if let failure {
          Text(failure).kitText(12, line: 17).foregroundStyle(theme.danger).fixedSize(horizontal: false, vertical: true)
        } else if let progress {
          ProgressAmount(done: progress.done, total: progress.total)
        } else if !detail.isEmpty {
          Text(detail).kitText(12).foregroundStyle(theme.fg3).lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
  }
}

// One choice among a few rows: the radio mark, a name, a line about it, and what belongs to
// this choice alone on the right (a "Found", a Choose… button). `problem` turns the line into
// what is wrong with the choice; `path` is the folder the choice stands for.
struct ChoiceRow<Status: View>: View {
  let title: String
  var detail = ""
  var problem = false
  var path: String? = nil
  var roomy = false   // a choice with a sentence or two under it: a little more air
  let selected: Bool
  let select: () -> Void
  @ViewBuilder let status: () -> Status
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Button(action: select) {
        HStack(alignment: .top, spacing: 12) {
          RadioMark(on: selected)
          VStack(alignment: .leading, spacing: roomy ? 4 : 3) {
            Text(title).kitText(14, .medium).foregroundStyle(theme.fg).lineLimit(1)
            if !detail.isEmpty {
              Text(detail)
                .kitText(12, line: roomy ? 17 : 16)
                .foregroundStyle(problem ? theme.danger : theme.fg3)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let path {
              HStack(spacing: 6) {
                KitIconView(icon: .folder, size: 13)
                Text(path).kitText(12).lineLimit(1).truncationMode(.middle).help(path)
              }
              .foregroundStyle(theme.fg2)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(selected ? .isSelected : [])
      HStack(spacing: 8) { status() }.frame(height: 26)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, roomy ? 14 : 12)
  }
}

// What a choice says on its right when it needs no control: a mark and a word ("Found", "In use")
struct ChoiceMark: View {
  let text: String
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(spacing: 8) {
      KitIconView(icon: .done, size: 15).foregroundStyle(theme.good)
      Text(text).kitText(12, .medium).foregroundStyle(theme.fg2)
    }
  }
}

// A row that opens or closes the rows under it ("Steam, display and updates")
struct DisclosureRow: View {
  let label: String
  @Binding var open: Bool
  @Environment(\.theme) private var theme

  var body: some View {
    Button { open.toggle() } label: {
      HStack(spacing: 8) {
        Text(label).kitText(14, .medium).foregroundStyle(theme.fg).lineLimit(1)
        Spacer(minLength: 0)
        KitIconView(icon: open ? .chevronDown : .chevronRight, size: 16).foregroundStyle(theme.fg2)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 11)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

// What went wrong with the main action, under it, in the danger colour; with the one action
// that helps on its right where there is one.
struct ProblemLine<Action: View>: View {
  let message: String
  @ViewBuilder let action: () -> Action
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(alignment: .center, spacing: 12) {
      Text(message)
        .kitText(12, line: 17)
        .foregroundStyle(theme.danger)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      action()
    }
  }
}

extension ProblemLine where Action == EmptyView {
  init(message: String) {
    self.init(message: message) { EmptyView() }
  }
}

// What the person has to do while the main action waits for them, under it
struct HintLine: View {
  let text: String
  @Environment(\.theme) private var theme

  var body: some View {
    Text(text).kitText(12).foregroundStyle(theme.fg2).fixedSize(horizontal: false, vertical: true)
  }
}

// What the app's updater shows in a window: its row is the same in every launcher. The app
// that owns the updater fills it in; the kit knows nothing of the updater itself.
struct AppUpdates {
  var version: String
  var available: Bool          // false in a build without an update feed
  var automatic: Bool
  var setAutomatic: (Bool) -> Void
  var check: () -> Void
}

struct UpdatesRow: View {
  let updates: AppUpdates

  var body: some View {
    SettingRow(label: "Automatic updates", value: "Version \(updates.version)",
               hint: updates.available ? nil : "This build has no update feed.", dimmed: !updates.available) {
      Button("Check Now") { updates.check() }
        .secondaryButton()
        .disabled(!updates.available)
      Toggle("Automatic updates", isOn: Binding(get: { updates.automatic }, set: { updates.setAutomatic($0) }))
        .toggleStyle(KitToggleStyle())
        .labelsHidden()
        .disabled(!updates.available)
    }
  }
}
