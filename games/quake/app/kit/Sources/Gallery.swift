// Every component of the kit on one sheet, in one theme: the "Components" frame of
// the design file (not published) rebuilt from the kit, for comparing the two and for seeing a theme
// whole. Under the design's three rows come the pieces the frame does not hold.

import SwiftUI

struct Gallery: View {
  let theme: Theme
  @State private var fps = 250
  @State private var bots = 1
  @State private var opens = "server"
  @State private var map = "q4dm7"
  @State private var on = true
  @State private var off = false
  @State private var open = false

  var body: some View {
    VStack(alignment: .leading, spacing: 40) {
      Text("Components").kitText(36, .bold).foregroundStyle(theme.fg)
      Text("Shared by every launcher and import window. Colours come from the file's variables, one theme per game (ql, q4, q1, q2, pack). This sheet is the \(theme.id) theme, drawn by the kit.")
        .kitText(16, line: 23)
        .foregroundStyle(theme.fg2)
        .frame(width: 1100, alignment: .leading)
      HStack(spacing: 40) {
        TrafficLights()
        PrimaryButton(title: "Play", icon: .play) {}.frame(width: 424)
        BusyStatus(label: "Starting Steam…", stage: 1).frame(width: 424)
      }
      HStack(spacing: 40) {
        Button("Check Now") {}.secondaryButton()
        MenuButton(title: "More") { [] }
        Toggle("On", isOn: $on).toggleStyle(KitToggleStyle()).labelsHidden()
        Toggle("Off", isOn: $off).toggleStyle(KitToggleStyle()).labelsHidden()
        Toggle("Disabled", isOn: $off).toggleStyle(KitToggleStyle()).labelsHidden().disabled(true)
        Segmented(name: "Frame cap", options: [.init(label: "125", value: 125), .init(label: "250", value: 250)],
                  selection: $fps, segmentWidth: 48)
        ProgressBar(fraction: 0.5).frame(width: 300)
        PopupButton(options: ["q4dm7"], selection: $map)
      }
      HStack(spacing: 40) {
        Marker(state: .pending)
        Marker(state: .current)
        Marker(state: .done)
        Marker(state: .failed)
        RadioMark(on: true)
        RadioMark(on: false)
      }
      Rectangle().fill(theme.border).frame(height: 1)
      HStack(alignment: .top, spacing: 40) {
        VStack(alignment: .leading, spacing: 16) {
          BusyStatus(label: "Signing In to Steam…", stage: 2)
          BusyStatus(label: "The Game Is Running", mark: .dot)
          PrimaryButton(title: "Install", icon: .download) {}.disabled(true)
          HStack(spacing: 12) {
            PrimaryButton(title: "Try Again", icon: .retry) {}
            Button("Show Logs") {}.secondaryButton(.tall)
          }
          Button("Cancel") {}.secondaryButton(.large, fullWidth: true)
          ProblemLine(message: "The game hasn't started. Steam may be waiting for you.") {
            Button("Show Steam") {}.secondaryButton()
          }
          HStack(spacing: 16) {
            Button("Install") {}.secondaryButton(.small)
            Button("Check Now") {}.secondaryButton().disabled(true)
            LinkButton(title: "ModDB") {}
            IconMenuButton(name: "More for this game") { [] }
            StatusDot(color: theme.good)
          }
        }
        .frame(width: 432)
        Panel {
          SettingRow(label: "Frame cap", hint: "Steam Cloud carries this to your other computers.") {
            Segmented(name: "Frame cap", options: [.init(label: "125", value: 125), .init(label: "250", value: 250)],
                      selection: $fps, segmentWidth: 48)
          }
          ToggleRow(label: "Retina", value: "3840 × 2160", isOn: $on)
          SettingRow(label: "Retina", hint: "This display has no Retina mode.", dimmed: true) {
            Toggle("Retina", isOn: $off).toggleStyle(KitToggleStyle()).labelsHidden().disabled(true)
          }
          SettingRow(label: "Play opens", hint: "Straight into the map.") {
            Segmented(name: "Play opens", options: [.init(label: "The menu", value: "menu"), .init(label: "My own server", value: "server")],
                      selection: $opens)
          }
          SettingRow(label: "Map") {
            PopupButton(options: ["q4dm7"], selection: $map, width: 132)
          }
          SettingRow(label: "Bots") {
            Segmented(name: "Bots", options: (0...3).map { Segmented<Int>.Option(label: String($0), value: $0, enabled: $0 != 3) },
                      selection: $bots, segmentWidth: 34)
          }
          DisclosureRow(label: "Steam, display and updates", open: $open)
        }
        .frame(width: 432)
        VStack(alignment: .leading, spacing: 16) {
          Panel {
            StepRow(title: "Wine, to run Windows programs", detail: "126 MB download", state: .done)
            StepRow(title: "Graphics on Metal", state: .current, progress: (62 << 20, 126 << 20))
            StepRow(title: "Steam, from Valve", state: .failed,
                    failure: "Steam's installer could not be downloaded. Check the network connection.")
            StepRow(title: "The game, in Steam", detail: "You sign in and install it there", state: .pending)
          }
          Panel {
            ChoiceRow(title: "Steam's copy", detail: "The whole game.", selected: true, select: {}) {
              ChoiceMark(text: "Found")
            }
            ChoiceRow(title: "A folder with the game's files", detail: "No pak1.pak in that folder.", problem: true,
                      path: "/Users/you/Downloads", selected: false, select: {}) {
              Button("Choose…") {}.secondaryButton(.small)
            }
          }
        }
        .frame(width: 432)
      }
    }
    .padding(64)
    .frame(width: 1560, alignment: .leading)
    .background(theme.bg)
    .theme(theme)
  }
}
