import AppKit
import SwiftUI

private enum Q3NativeMetrics {
  static let width: CGFloat = 760
  static let headerHeight: CGFloat = 176
  static let side: CGFloat = 24
  static let columnSpacing: CGFloat = 20
  static let columnWidth: CGFloat = (width - side * 2 - columnSpacing) / 2
}

private struct Q3NativeHeader: View {
  let art: HeaderArt
  @Environment(\.theme) private var theme
  @Environment(\.kitChrome) private var chrome

  var body: some View {
    ZStack(alignment: .topLeading) {
      if Kit.art(art.hero.file) != nil {
        ArtView(art: art.hero)
      } else {
        ZStack {
          LinearGradient(
            colors: [Color(rgba: 0x241315FF), Color(rgba: 0x171112FF), theme.bg],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
          RadialGradient(
            colors: [theme.accent.opacity(0.32), Color.clear],
            center: UnitPoint(x: 0.78, y: 0.25),
            startRadius: 16,
            endRadius: 340
          )
        }
        .frame(width: Q3NativeMetrics.width, height: Q3NativeMetrics.headerHeight)
      }
      LinearGradient(stops: [
        .init(color: Color(rgba: 0x00000066), location: 0),
        .init(color: theme.bgClear, location: 0.30),
        .init(color: theme.bgVeil, location: 0.72),
        .init(color: theme.bg, location: 1),
      ], startPoint: .top, endPoint: .bottom)
      if chrome == .picture {
        TrafficLights().offset(x: 16, y: 16)
      }
      if Kit.art(art.logo.file) != nil {
        ArtView(art: art.logo)
          .offset(x: art.logo.box.minX, y: art.logo.box.minY)
          .accessibilityHidden(false)
          .accessibilityLabel(art.name)
          .accessibilityAddTraits(.isHeader)
      } else {
        VStack(alignment: .leading, spacing: 6) {
          Text(art.name.uppercased())
            .kitDisplay(40, tracking: 2.2)
            .foregroundStyle(theme.fg)
            .shadow(color: Color(rgba: 0x00000099), radius: 8, x: 0, y: 2)
          RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(LinearGradient(colors: [theme.accentHi, theme.accent], startPoint: .leading, endPoint: .trailing))
            .frame(width: 72, height: 3)
        }
        .offset(x: 24, y: 94)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(art.name)
        .accessibilityAddTraits(.isHeader)
      }
    }
    .frame(width: Q3NativeMetrics.width, height: Q3NativeMetrics.headerHeight, alignment: .topLeading)
    .clipped()
  }
}

private struct Q3NativeWindow<Content: View>: View {
  let art: HeaderArt
  @ViewBuilder let content: () -> Content
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(spacing: 0) {
      Q3NativeHeader(art: art)
      VStack(alignment: .leading, spacing: 14) {
        content()
      }
      .padding(EdgeInsets(top: 12, leading: Q3NativeMetrics.side, bottom: 16, trailing: Q3NativeMetrics.side))
      .frame(width: Q3NativeMetrics.width, alignment: .leading)
    }
    .frame(width: Q3NativeMetrics.width)
    .background(theme.bg)
    .foregroundStyle(theme.fg)
  }
}

private struct Q3NativeWindowLevel: NSViewRepresentable {
  let floating: Bool

  func makeNSView(context: Context) -> LevelView {
    let view = LevelView()
    view.floating = floating
    return view
  }

  func updateNSView(_ view: LevelView, context: Context) {
    view.floating = floating
    view.applyLevel()
  }

  static func dismantleNSView(_ view: LevelView, coordinator: Coordinator) {
    view.resetLevel()
  }

  final class LevelView: NSView {
    var floating = false
    private weak var lastWindow: NSWindow?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      super.viewWillMove(toWindow: newWindow)
      if newWindow !== window {
        resetLevel()
      }
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      applyLevel()
    }

    func applyLevel() {
      guard let window else { return }
      lastWindow = window
      let target: NSWindow.Level = floating ? .floating : .normal
      if window.level != target {
        let wasFloating = window.level == .floating
        window.level = target
        if wasFloating && !floating {
          window.orderFrontRegardless()
          if NSApp?.isActive == true {
            window.makeKey()
          }
        }
      }
    }

    func resetLevel() {
      if let targetWindow = window ?? lastWindow, targetWindow.level != .normal {
        targetWindow.level = .normal
      }
      lastWindow = nil
    }
  }
}

struct Q3NativeOnboardingWindow: View {
  @ObservedObject var model: Q3NativeOnboardingModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var phaseAnimation: Animation? {
    reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)
  }

  private var phaseTransition: AnyTransition {
    reduceMotion
      ? .opacity
      : .asymmetric(
          insertion: .opacity.combined(with: .offset(y: 6)),
          removal: .opacity.combined(with: .offset(y: -4))
        )
  }

  var body: some View {
    Q3NativeWindow(art: Q3NativeArt.header) {
      Group {
        switch model.phase {
        case .choices:
          Q3NativeChoicesView(model: model)
            .transition(phaseTransition)
        case let .depotGuide(kind):
          Q3NativeDepotGuideView(model: model, kind: kind)
            .transition(phaseTransition)
        }
      }
      .animation(phaseAnimation, value: model.phase)

      Q3NativeFooter()
    }
    .background(
      Q3NativeWindowLevel(floating: model.isDepotGuide)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    )
    .theme(.q3)
  }
}

private struct Q3NativeHover<Content: View>: View {
  @State private var over = false
  @ViewBuilder let content: (Bool) -> Content

  var body: some View {
    content(over).onHover { over = $0 }
  }
}

private struct Q3NativeSecondaryButtonStyle: ButtonStyle {
  enum Size {
    case small, large

    var height: CGFloat {
      switch self {
      case .small: return 26
      case .large: return 44
      }
    }

    var padding: CGFloat {
      switch self {
      case .small: return 10
      case .large: return 14
      }
    }

    var fontSize: CGFloat {
      switch self {
      case .small: return 13
      case .large: return 16
      }
    }

    var tracking: CGFloat {
      switch self {
      case .small: return 0.9
      case .large: return 1.1
      }
    }
  }

  var size: Size = .large
  var fullWidth = false
  @Environment(\.theme) private var theme
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    return Q3NativeHover { over in
      configuration.label
        .lineLimit(1)
        .padding(.horizontal, size.padding)
        .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: size.height, maxHeight: size.height)
        .background(shape.fill(configuration.isPressed ? theme.surfaceHi : theme.surface))
        .overlay(shape.strokeBorder(over && enabled ? theme.fg3 : theme.border, lineWidth: 1))
        .opacity(enabled ? 1 : 0.45)
        .contentShape(shape)
    }
  }
}

private struct Q3NativeSecondaryButton: View {
  let title: String
  var icon: String? = nil
  var iconColor: Color? = nil
  var textColor: Color? = nil
  var size: Q3NativeSecondaryButtonStyle.Size = .large
  var fullWidth = false
  var accessibilityName: String? = nil
  let action: () -> Void
  @Environment(\.theme) private var theme

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let icon {
          Image(systemName: icon)
            .font(.system(size: size == .small ? 11 : 13, weight: .semibold))
            .foregroundStyle(iconColor ?? theme.fg2)
            .accessibilityHidden(true)
        }
        Text(title.uppercased())
          .kitDisplayCentred(size.fontSize, tracking: size.tracking)
          .foregroundStyle(textColor ?? theme.fg)
      }
    }
    .buttonStyle(Q3NativeSecondaryButtonStyle(size: size, fullWidth: fullWidth))
    .accessibilityLabel(accessibilityName ?? title)
  }
}

private struct Q3NativeSegmented<Value: Hashable>: View {
  struct Option {
    let label: String
    let value: Value
  }

  let name: String
  let options: [Option]
  @Binding var selection: Value
  @Environment(\.theme) private var theme
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    HStack(spacing: 2) {
      ForEach(options, id: \.value) { option in
        let selected = option.value == selection
        Button { selection = option.value } label: {
          Text(option.label.uppercased())
            .kitDisplayCentred(13, tracking: 0.7)
            .foregroundStyle(selected ? theme.fg : theme.fg2)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? theme.surfaceHi : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(2)
    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surface))
    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
    .opacity(enabled ? 1 : 0.45)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(name)
  }
}

private struct Q3NativeModPicker: View {
  let mods: [Q3NativeMod]
  let selectedID: String
  let selectedName: String
  let onSelect: @MainActor (String) -> Void
  @Environment(\.theme) private var theme

  var body: some View {
    MenuButtonCore(items: {
      mods.map { mod in
        let id = mod.id
        return KitMenuItem(
          title: mod.name,
          checked: id.lowercased() == selectedID.lowercased()
        ) {
          MainActor.assumeIsolated {
            onSelect(id)
          }
        }
      }
    }) {
      HStack(spacing: 6) {
        Text(selectedName.uppercased())
          .kitDisplayCentred(13, tracking: 0.8)
          .foregroundStyle(theme.fg)
          .lineLimit(1)
        KitIconView(icon: .chevronsUpDown, size: 12)
          .foregroundStyle(theme.fg2)
      }
    }
    .buttonStyle(Q3NativeSecondaryButtonStyle(size: .small))
    .accessibilityLabel("Game or Mod")
    .accessibilityValue(selectedName)
  }
}

private struct Q3NativeCatalogModPicker: View {
  let entries: [Q3NativeCatalogMod]
  let selectedID: String
  let selectedEntry: Q3NativeCatalogMod
  let onSelect: @MainActor (String) -> Void
  @Environment(\.theme) private var theme

  var body: some View {
    MenuButtonCore(items: {
      entries.map { entry in
        let id = entry.id
        return KitMenuItem(
          title: entry.menuTitle,
          checked: id == selectedID
        ) {
          MainActor.assumeIsolated {
            onSelect(id)
          }
        }
      }
    }) {
      HStack(spacing: 6) {
        if selectedEntry.installed {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(theme.good)
            .accessibilityHidden(true)
        }
        Text(selectedEntry.name.uppercased())
          .kitDisplayCentred(13, tracking: 0.8)
          .foregroundStyle(theme.fg)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
        Spacer(minLength: 4)
        Text(selectedEntry.sizeLabel)
          .kitText(11)
          .foregroundStyle(theme.fg3)
          .lineLimit(1)
          .monospacedDigit()
        KitIconView(icon: .chevronsUpDown, size: 12)
          .foregroundStyle(theme.fg2)
      }
    }
    .buttonStyle(Q3NativeSecondaryButtonStyle(size: .small, fullWidth: true))
    .accessibilityLabel("Install mod")
    .accessibilityValue(selectedEntry.menuTitle)
  }
}

private struct Q3NativeBusyStatus: View {
  let label: String
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(spacing: 10) {
      Spinner()
      Text(label.uppercased())
        .kitDisplayCentred(18, tracking: 1.2)
        .foregroundStyle(theme.fg2)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
    .padding(.horizontal, 12)
    .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.surface))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
  }
}

private struct Q3NativeStepMarker: View {
  let state: StepState
  @Environment(\.theme) private var theme

  var body: some View {
    Group {
      switch state {
      case .pending:
        Circle()
          .strokeBorder(theme.fg3, lineWidth: 1.5)
          .frame(width: 15, height: 15)
          .accessibilityHidden(true)
      case .current:
        Spinner()
      case .done:
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(theme.good)
          .accessibilityLabel("Done")
      case .failed:
        KitIconView(icon: .failed)
          .foregroundStyle(theme.danger)
          .accessibilityHidden(false)
          .accessibilityLabel("Failed")
      }
    }
    .frame(width: 18, height: 18)
  }
}

private struct Q3NativePathLine: View {
  let path: String
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(spacing: 6) {
      KitIconView(icon: .folder, size: 13)
      Text(path)
        .kitText(12)
        .lineLimit(1)
        .truncationMode(.middle)
        .help(path)
    }
    .foregroundStyle(theme.fg2)
  }
}

private struct Q3NativeHeaderBadge: View {
  let title: String
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: "checkmark.circle.fill")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(theme.good)
        .accessibilityHidden(true)
      Text(title)
        .kitDisplay(13, tracking: 0.6)
        .foregroundStyle(theme.good)
    }
    .transition(.opacity)
  }
}

private struct Q3NativeSectionHeader<Trailing: View>: View {
  let title: String
  @ViewBuilder let trailing: () -> Trailing
  @Environment(\.theme) private var theme

  var body: some View {
    HStack {
      Text(title)
        .kitDisplay(13, tracking: 1.4)
        .foregroundStyle(theme.fg2)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      trailing()
    }
    .frame(minHeight: 16)
  }
}

private extension Q3NativeSectionHeader where Trailing == EmptyView {
  init(title: String) {
    self.init(title: title) { EmptyView() }
  }
}

private struct Q3NativeSettingRow<Control: View>: View {
  let title: String
  var hint: String? = nil
  @ViewBuilder let control: () -> Control
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .kitDisplay(16, tracking: 0.6)
          .foregroundStyle(theme.fg)
          .lineLimit(1)
        if let hint {
          Text(hint)
            .kitText(12, line: 16)
            .foregroundStyle(theme.fg3)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 8) { control() }.fixedSize()
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 9)
  }
}

private struct Q3NativeChoiceRow<Status: View>: View {
  let title: String
  var detail = ""
  var problem = false
  var path: String? = nil
  var detailBadge: String? = nil
  let selected: Bool
  let select: () -> Void
  @ViewBuilder let status: () -> Status
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .center, spacing: 8) {
        Button(action: select) {
          HStack(alignment: .center, spacing: 10) {
            RadioMark(on: selected)
            Text(title)
              .kitDisplay(16, tracking: 0.6)
              .foregroundStyle(theme.fg)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
        HStack(spacing: 6) { status() }.fixedSize()
      }
      if !detail.isEmpty || detailBadge != nil || path != nil {
        VStack(alignment: .leading, spacing: 2) {
          if !detail.isEmpty || detailBadge != nil {
            HStack(alignment: .top, spacing: 8) {
              if !detail.isEmpty {
                Text(detail)
                  .kitText(12, line: 16)
                  .foregroundStyle(problem ? theme.danger : theme.fg3)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(maxWidth: .infinity, alignment: .leading)
              } else {
                Spacer(minLength: 0)
              }
              if let detailBadge {
                ChoiceMark(text: detailBadge)
                  .fixedSize()
              }
            }
          }
          if let path {
            Q3NativePathLine(path: path)
          }
        }
        .padding(.leading, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }
}

struct Q3NativeChoicesView: View {
  @ObservedObject var model: Q3NativeOnboardingModel
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var isBusy: Bool {
    model.fetching || model.playing != nil
  }

  private var needsDepotDownload: Bool {
    !isBusy && model.choice == .depot && !model.depotFound
  }

  private var primaryIsGetSteam: Bool {
    needsDepotDownload && model.steamApp == .absent
  }

  private var showTeamArenaRow: Bool {
    model.readyOn != nil && !model.missionpackReady &&
      (model.taAvailableToImport || model.taDepotState == "downloading")
  }

  private var showAddTeamArenaLink: Bool {
    model.readyOn != nil && !model.missionpackReady && !showTeamArenaRow && !model.autoCloned && !isBusy && !model.isInstallingMod
  }

  var body: some View {
    HStack(alignment: .top, spacing: Q3NativeMetrics.columnSpacing) {
      VStack(alignment: .leading, spacing: 12) {
        gameFilesSection
        configSection
      }
      .frame(width: Q3NativeMetrics.columnWidth, alignment: .leading)

      VStack(alignment: .leading, spacing: 12) {
        launchOptionsSection
        actionArea
      }
      .frame(width: Q3NativeMetrics.columnWidth, alignment: .leading)
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.autoCloned)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.importedConfigFrom)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.configNotice)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.canPlaySelected)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.showModPicker)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.isInstallingMod)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.steamApp)
  }

  private var gameFilesSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      Q3NativeSectionHeader(title: "GAME FILES") {
        if model.autoCloned {
          Q3NativeHeaderBadge(title: "Ready")
        } else if showAddTeamArenaLink {
          Button {
            model.startSteamDepotGuide(for: .missionpack)
          } label: {
            Text("ADD TEAM ARENA")
              .kitDisplay(12, tracking: 0.8)
              .foregroundStyle(theme.accentText)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Add Team Arena")
        }
      }
      Panel {
        depotRow
        if model.steamInstallFound || model.readyOn == .steam {
          steamInstallRow
        }
        folderRow
        if showTeamArenaRow {
          teamArenaRow
        }
      }
    }
  }

  private var depotRow: some View {
    Q3NativeChoiceRow(
      title: model.readyOn == .depot ? (model.inUseLabel ?? "Steam (macOS)") : "Steam (macOS)",
      detail: depotDetail,
      problem: !(model.status["depot_message"] ?? "").isEmpty,
      path: model.depotDisplayPath,
      selected: model.choice == .depot,
      select: { model.select(.depot) }
    ) {
      if model.inUse == .depot {
        ChoiceMark(text: "In use")
      } else if model.depotFound {
        ChoiceMark(text: "Found")
      } else if model.depotState == "downloading" {
        Text("\(model.depotPaks) of 9")
          .kitText(12, .medium)
          .foregroundStyle(theme.fg2)
          .monospacedDigit()
      }
    }
  }

  private var depotDetail: String {
    let err = model.status["depot_message"] ?? ""
    if !err.isEmpty { return err }
    if model.inUse == .depot {
      return model.missionpackReady
        ? "Quake III Arena and Team Arena ready."
        : "Game files ready."
    }
    if model.depotFound {
      return "Ready in your Steam library."
    }
    if model.depotState == "downloading" {
      return "Steam is downloading Quake III Arena."
    }
    return "Download Quake III Arena with your Mac Steam app."
  }

  private var steamInstallRow: some View {
    Q3NativeChoiceRow(
      title: model.steamInstallSourceLabel,
      detail: steamInstallDetail,
      problem: !(model.status["steam_message"] ?? "").isEmpty,
      path: model.steamInstallDisplayPath,
      selected: model.choice == .steam,
      select: { model.select(.steam) }
    ) {
      if model.inUse == .steam {
        ChoiceMark(text: "In use")
      } else {
        ChoiceMark(text: "Found")
      }
    }
  }

  private var steamInstallDetail: String {
    let err = model.status["steam_message"] ?? ""
    if !err.isEmpty { return err }
    if model.inUse == .steam {
      return model.missionpackReady
        ? "Quake III Arena and Team Arena ready."
        : "Game files ready."
    }
    return "Found on this Mac. Ready to copy."
  }

  private var folderRow: some View {
    Q3NativeChoiceRow(
      title: model.readyOn == .folder && model.looked == nil
        ? (model.inUseLabel ?? "Existing Quake III Arena folder")
        : "Existing Quake III Arena folder",
      detail: folderDetail,
      problem: model.folderState == "missing",
      path: model.folderDisplayPath,
      detailBadge: model.inUse == .folder ? "In use" : nil,
      selected: model.choice == .folder,
      select: { model.select(.folder) }
    ) {
      Q3NativeSecondaryButton(title: "Choose…", size: .small) {
        model.chooseFolder()
      }
    }
  }

  private var folderDetail: String {
    switch model.folderState {
    case "ok":
      return model.folderHasTeamArena
        ? "Game files and Team Arena found."
        : "Game files found."
    case "importing":
      return "Copying game files…"
    case "missing":
      return model.folderMessage.isEmpty ? "No baseq3 game files in that folder." : model.folderMessage
    default:
      return "Pick a Quake III Arena folder or pak0.pk3 from another computer."
    }
  }

  private var teamArenaRow: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .center, spacing: 8) {
        Text("Team Arena")
          .kitDisplay(15, tracking: 0.5)
          .foregroundStyle(theme.fg)
          .lineLimit(1)
        Spacer(minLength: 4)
        if model.taAvailableToImport {
          Q3NativeSecondaryButton(
            title: model.importingTeamArena ? "Importing…" : "Import",
            size: .small,
            accessibilityName: "Import Team Arena"
          ) {
            model.importTeamArena()
          }
          .disabled(isBusy || model.isConfigBusy || model.isInstallingMod)
          .fixedSize()
        } else {
          Text("Downloading…")
            .kitText(12, .medium)
            .foregroundStyle(theme.fg2)
        }
      }
      Text(model.taAvailableToImport ? "Expansion files found. Ready to import." : "Steam is downloading Team Arena.")
        .kitText(12, line: 16)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
      if let path = model.taImportDisplayPath {
        Q3NativePathLine(path: path)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }

  private var configSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      Q3NativeSectionHeader(title: "CONFIG") {
        if let notice = model.configNotice {
          Q3NativeHeaderBadge(title: notice)
        } else if model.importedConfigFrom != nil {
          Q3NativeHeaderBadge(title: "Imported")
        }
      }
      Panel {
        configCurrentRow
        configActionsRow
        if let detectedDir = model.detectedConfigDir, detectedDir != model.importedConfigFrom {
          configDetectedRow(path: detectedDir)
        }
      }
      if let configProblem = model.configProblem {
        ProblemLine(message: configProblem)
      }
    }
  }

  private var configActionsRow: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Q3NativeSecondaryButton(
          title: model.applyingDefaults ? "Applying…" : "Pro Defaults",
          size: .small,
          fullWidth: true,
          accessibilityName: "Apply Pro Defaults"
        ) {
          model.applyProDefaults()
        }
        .disabled(!model.canApplyDefaults)

        Q3NativeSecondaryButton(
          title: model.syncingConfig ? "Syncing…" : "Sync to Mods",
          size: .small,
          fullWidth: true,
          accessibilityName: "Sync Config to Mods"
        ) {
          model.syncConfigToMods()
        }
        .disabled(!model.canSyncConfigToMods)
      }
      Text("Pro Defaults sets crisp graphics, FOV 110, netcode, and bright-green TankJr enemies for mods without changing your own model, binds, or sensitivity. Sync to Mods copies your binds and settings to mods; both back up existing configs.")
        .kitText(12, line: 16)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }

  private var configCurrentRow: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .center, spacing: 8) {
        Text("Player config")
          .kitDisplay(16, tracking: 0.6)
          .foregroundStyle(theme.fg)
          .lineLimit(1)
        Spacer(minLength: 4)
        Q3NativeSecondaryButton(title: "Open Folder", size: .small) {
          model.openConfigFolder()
        }
        .disabled(model.homeConfigDir == nil)
        .fixedSize()
      }
      Text(configCurrentDetail)
        .kitText(12, line: 16)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
      if let displayPath = model.importedConfigFrom ?? model.homeConfigDir {
        Q3NativePathLine(path: displayPath)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }

  private var configCurrentDetail: String {
    if model.importedConfigFrom != nil {
      return "Imported config active."
    }
    if model.homeConfigPresent {
      return "Saved in your Quake III Arena config folder."
    }
    return "Using clean default config."
  }

  private func configDetectedRow(path: String) -> some View {
    let count = model.detectedConfigCount
    let countText = count == 1 ? "1 .cfg file found." : (count > 0 ? "\(count) .cfg files found." : "Existing config found.")
    let sourceTitle = model.detectedConfigLabel ?? "Existing config"
    return VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .center, spacing: 8) {
        Text(sourceTitle)
          .kitDisplay(15, tracking: 0.5)
          .foregroundStyle(theme.fg)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
        Spacer(minLength: 4)
        Q3NativeSecondaryButton(
          title: model.importingConfig ? "Importing…" : "Import Config",
          size: .small
        ) {
          model.importDetectedConfig()
        }
        .disabled(model.isConfigBusy || isBusy || model.isInstallingMod)
        .fixedSize()
      }
      Text(countText)
        .kitText(12, line: 16)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
      Q3NativePathLine(path: path)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }

  private var launchOptionsSection: some View {
    let fpsBinding = Binding<Q3NativeFrameCap>(
      get: { model.frameCap },
      set: { model.setFrameCap($0) }
    )
    let hudBinding = Binding<Bool>(
      get: { model.metalHUD },
      set: { model.setMetalHUD($0) }
    )
    let skipBinding = Binding<Bool>(
      get: { model.skipLauncher },
      set: { model.setSkipLauncher($0) }
    )
    let debugBinding = Binding<Bool>(
      get: { model.debugLogging },
      set: { model.setDebugLogging($0) }
    )
    let controlsDisabled = !model.loaded || isBusy

    return VStack(alignment: .leading, spacing: 6) {
      Q3NativeSectionHeader(title: "LAUNCH OPTIONS")
      Panel {
        if model.showModPicker {
          Q3NativeSettingRow(title: "Game / Mod") {
            Q3NativeModPicker(
              mods: model.mods,
              selectedID: model.selectedMod,
              selectedName: model.selectedModDisplayName
            ) { modID in
              model.setSelectedMod(modID)
            }
            .disabled(controlsDisabled || model.isInstallingMod)
          }
        }

        installModsRow(controlsDisabled: controlsDisabled)

        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .center, spacing: 10) {
            Text("FPS cap")
              .kitDisplay(16, tracking: 0.6)
              .foregroundStyle(theme.fg)
              .lineLimit(1)
            Spacer(minLength: 4)
            Q3NativeSegmented(
              name: "FPS cap",
              options: Q3NativeFrameCap.allCases.map {
                Q3NativeSegmented<Q3NativeFrameCap>.Option(label: $0.label, value: $0)
              },
              selection: fpsBinding
            )
            .disabled(controlsDisabled)
            .fixedSize()
          }
          Text("Classic Quake III movement physics depend on frame rate.")
            .kitText(12, line: 16)
            .foregroundStyle(theme.fg3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)

        Q3NativeSettingRow(title: "Metal Performance HUD") {
          Toggle("Metal Performance HUD", isOn: hudBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        Q3NativeSettingRow(
          title: "Skip launcher on startup",
          hint: "Hold Option when opening to show this window."
        ) {
          Toggle("Skip launcher on startup", isOn: skipBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        Q3NativeSettingRow(
          title: "Debug logging",
          hint: "Saves detailed frame stats for bug reports; slight FPS cost."
        ) {
          Toggle("Debug logging", isOn: debugBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        Q3NativeSettingRow(
          title: "Diagnostic logs",
          hint: "Saves a redacted zip for bug reports."
        ) {
          Q3NativeSecondaryButton(
            title: model.collectingLogs ? "Collecting…" : "Collect Logs…",
            size: .small
          ) {
            model.collectLogs()
          }
          .disabled(model.collectingLogs)
        }
      }
      if let prefsProblem = model.prefsProblem {
        ProblemLine(message: prefsProblem)
      }
    }
  }

  private var modDownloadButtonTitle: String {
    if model.isInstallingMod { return "Downloading…" }
    return model.selectedCatalogMod.installed ? "Reinstall" : "Download"
  }

  private var modDownloadAccessibilityLabel: String {
    if model.isInstallingMod { return model.installingModLabel }
    let verb = model.selectedCatalogMod.installed ? "Reinstall" : "Download"
    return "\(verb) \(model.selectedCatalogMod.name)"
  }

  private func installModsRow(controlsDisabled: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 8) {
        Text("Install mod")
          .kitDisplay(16, tracking: 0.6)
          .foregroundStyle(theme.fg)
          .lineLimit(1)
        Spacer(minLength: 4)
        Q3NativeSecondaryButton(title: "Open Mods Folder", size: .small) {
          model.openModsFolder()
        }
        .disabled(model.modsDir == nil)
        .fixedSize()
      }

      if model.isInstallingMod {
        HStack(spacing: 6) {
          Spinner(size: 12)
          Text(model.installingModLabel)
            .kitText(12, .medium)
            .foregroundStyle(theme.fg2)
            .lineLimit(1)
        }
      } else {
        Text(
          model.selectedCatalogMod.installed
            ? "\(model.selectedCatalogMod.name) is installed in your Mods folder."
            : "Download CPMA, OSP, or DeFRaG into your Mods folder."
        )
        .kitText(12, line: 16)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
      }

      HStack(spacing: 8) {
        Q3NativeCatalogModPicker(
          entries: model.modCatalog,
          selectedID: model.selectedCatalogModID,
          selectedEntry: model.selectedCatalogMod
        ) { modID in
          model.selectCatalogMod(modID)
        }
        .disabled(controlsDisabled || model.isInstallingMod)

        Q3NativeSecondaryButton(
          title: modDownloadButtonTitle,
          size: .small,
          accessibilityName: modDownloadAccessibilityLabel
        ) {
          model.installSelectedCatalogMod()
        }
        .disabled(!model.canInstallSelectedCatalogMod)
        .fixedSize()
      }

      if let modsProblem = model.modsProblem {
        ProblemLine(message: modsProblem)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 9)
  }

  @ViewBuilder
  private var actionArea: some View {
    VStack(alignment: .leading, spacing: 10) {
      if isBusy {
        Q3NativeBusyStatus(label: model.importingTeamArena ? "Copying Team Arena…" : "Copying Game Files…")
        if let progress = model.importProgress {
          ProgressAmount(done: progress.done, total: progress.total)
        }
      } else if primaryIsGetSteam {
        PrimaryButton(title: "Get Steam", icon: .external) {
          model.openGetSteam()
        }
        .keyboardShortcut(.defaultAction)

        Q3NativeSecondaryButton(title: "Open Download Guide", size: .large, fullWidth: true) {
          model.startSteamDepotGuide(for: .baseq3)
        }
      } else if needsDepotDownload {
        PrimaryButton(title: "Download via macOS Steam", icon: .download) {
          model.startSteamDepotGuide(for: .baseq3)
        }
        .keyboardShortcut(.defaultAction)
      } else {
        PrimaryButton(title: model.playsAtOnce ? "Play" : "Import & Play", icon: .play) {
          model.play()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!model.canPlaySelected || model.isConfigBusy || model.isInstallingMod)
      }

      if let problem = model.problem {
        ProblemLine(message: problem)
      }
    }
  }
}

struct Q3NativeDepotGuideView: View {
  @ObservedObject var model: Q3NativeOnboardingModel
  let kind: Q3NativeDepotKind
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var smoothAnimation: Animation? {
    reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)
  }

  private var activeSnapshot: Q3NativeDepotSnapshot {
    kind == .missionpack ? model.taDepotSnapshot : model.depotSnapshot
  }

  private var isImporting: Bool {
    kind == .missionpack ? model.importingTeamArena : model.using
  }

  private var headerTitle: String {
    kind == .missionpack ? "ADD TEAM ARENA VIA MACOS STEAM" : "DOWNLOAD VIA MACOS STEAM"
  }

  private var headerSubtitle: String {
    kind == .missionpack
      ? "Click Steam's console, press ⌘V and Enter. This window stays on top and imports Team Arena automatically."
      : "Click Steam's console, press ⌘V and Enter. This window stays on top and prepares the files automatically."
  }

  private var copyStepTitle: String {
    if isImporting {
      return kind == .missionpack ? "Copying Team Arena…" : "Copying game files…"
    }
    if model.autoCloned {
      return kind == .missionpack ? "Team Arena ready" : "Game files ready"
    }
    return kind == .missionpack ? "Copy Team Arena into Quake III Arena Native" : "Copy files into Quake III Arena Native"
  }

  var body: some View {
    let snap = activeSnapshot
    let downloadingStepState: StepState = isImporting || snap.allReady ? .done : .current
    let copyStepState: StepState = isImporting ? .current : (model.autoCloned ? .done : .pending)

    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 3) {
        Text(headerTitle)
          .kitDisplay(19, tracking: 1.2)
          .foregroundStyle(theme.fg)
          .accessibilityAddTraits(.isHeader)
        Text(headerSubtitle)
          .kitText(12, line: 17)
          .foregroundStyle(theme.fg3)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack(alignment: .top, spacing: Q3NativeMetrics.columnSpacing) {
        VStack(alignment: .leading, spacing: 12) {
          Panel {
            VStack(alignment: .leading, spacing: 10) {
              HStack(alignment: .center, spacing: 10) {
                Q3NativeStepMarker(state: .done)
                Text("Press ⌘V and Enter in Steam's console")
                  .kitDisplay(16, tracking: 0.6)
                  .foregroundStyle(theme.fg)
                  .lineLimit(1)
                  .minimumScaleFactor(0.85)
              }

              HStack(spacing: 8) {
                Text(kind.command)
                  .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                  .foregroundStyle(theme.fg)
                  .lineLimit(1)
                  .minimumScaleFactor(0.9)
                  .textSelection(.enabled)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 9)
                  .padding(.vertical, 6)
                  .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                      .fill(theme.surface)
                  )
                  .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                      .strokeBorder(model.copiedFeedback ? theme.good.opacity(0.75) : theme.border, lineWidth: 1)
                  )

                Q3NativeSecondaryButton(
                  title: model.copiedFeedback ? "Copied" : "Copy",
                  icon: model.copiedFeedback ? "checkmark.circle.fill" : "doc.on.doc",
                  iconColor: model.copiedFeedback ? theme.good : theme.fg2,
                  textColor: model.copiedFeedback ? theme.good : theme.fg,
                  size: .small,
                  accessibilityName: "Copy download command"
                ) {
                  model.copyDepotCommand(for: kind)
                }
                .fixedSize()
              }

              HStack(spacing: 14) {
                if model.steamApp == .absent {
                  LinkButton(title: "Get Steam") {
                    model.openGetSteam()
                  }
                }
                LinkButton(title: "Open Steam Console") {
                  model.reopenSteamConsole()
                }
                if model.steamApp == .stopped {
                  Button(model.openingSteam ? "Starting Steam…" : "Open Steam") {
                    model.triggerOpenSteam()
                  }
                  .buttonStyle(.plain)
                  .kitText(13, .medium)
                  .foregroundStyle(theme.warning)
                  .disabled(model.openingSteam)
                }
              }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .animation(smoothAnimation, value: model.copiedFeedback)
          }

          if let problem = model.problem {
            ProblemLine(message: problem)
          }

          if isImporting {
            Q3NativeBusyStatus(label: kind == .missionpack ? "Copying Team Arena…" : "Copying Game Files…")
          } else {
            Q3NativeSecondaryButton(title: "Back", size: .large, fullWidth: true) {
              model.cancelDepotGuide()
            }
          }
        }
        .frame(width: Q3NativeMetrics.columnWidth, alignment: .leading)

        Panel {
          VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
              Q3NativeStepMarker(state: downloadingStepState)
              Text(snap.allReady ? (kind == .missionpack ? "Download complete" : "All files downloaded") : "Waiting for Steam download")
                .kitDisplay(16, tracking: 0.6)
                .foregroundStyle(theme.fg)
                .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 8) {
              Q3NativePakGroupProgressRow(
                name: kind.fileSummary,
                snapshot: snap
              )

              if kind == .baseq3 && (model.taDepotSnapshot.depotExists || model.taDepotSnapshot.validPaks > 0) {
                Q3NativePakGroupProgressRow(
                  name: Q3NativeDepotKind.missionpack.fileSummary,
                  snapshot: model.taDepotSnapshot
                )
              }
            }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 12)
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snap.validPaks)
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snap.totalBytes)

          VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
              Q3NativeStepMarker(state: copyStepState)
              Text(copyStepTitle)
                .kitDisplay(16, tracking: 0.6)
                .foregroundStyle(copyStepState == .pending ? theme.fg2 : theme.fg)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            if isImporting, let progress = model.importProgress {
              ProgressAmount(done: progress.done, total: progress.total)
                .padding(.leading, 28)
            } else if isImporting {
              Text("Preparing game files…")
                .kitText(12)
                .foregroundStyle(theme.fg3)
                .lineLimit(1)
                .padding(.leading, 28)
            } else if !model.autoCloned {
              Text(
                kind == .missionpack
                  ? "Runs automatically once the download finishes."
                  : "Runs automatically once all \(kind.expectedPaks) files finish."
              )
                .kitText(12)
                .foregroundStyle(theme.fg3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 28)
            }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 11)
        }
        .frame(width: Q3NativeMetrics.columnWidth, alignment: .leading)
      }
    }
  }
}

private func q3FileSizeLabel(_ bytes: Int64) -> String {
  if bytes < 10_485_760 {
    if bytes < 1_048_576 {
      let kb = max(1, (bytes + 512) / 1024)
      return "\(kb) KB"
    }
    let mb = (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))
    return "\(mb) MB"
  }
  return "\(megabytes(bytes)) MB"
}

private struct Q3NativePakGroupProgressRow: View {
  let name: String
  let snapshot: Q3NativeDepotSnapshot
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var statusLabel: String {
    if snapshot.allReady {
      if snapshot.expectedPaks == 1 {
        return snapshot.totalBytes > 0 ? "Found (\(q3FileSizeLabel(snapshot.totalBytes)))" : "Found"
      }
      return q3FileSizeLabel(snapshot.totalBytes)
    }
    if snapshot.hasTempFiles {
      return "Downloading…"
    }
    if snapshot.filesReady {
      return "Verifying…"
    }
    if snapshot.presentPaks > 0 {
      if snapshot.expectedPaks == 1 {
        return "Downloading…"
      }
      return "\(snapshot.validPaks) of \(snapshot.expectedPaks) files"
    }
    return snapshot.expectedPaks == 1 ? "Waiting for download" : "Waiting for Steam…"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Text(name)
          .font(.system(size: 12, weight: .medium, design: .monospaced))
          .foregroundStyle(snapshot.allReady ? theme.fg : theme.fg2)
          .lineLimit(1)
        Spacer(minLength: 0)
        if snapshot.allReady {
          HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(theme.good)
              .accessibilityHidden(true)
            Text(statusLabel)
              .kitText(11, .medium)
              .foregroundStyle(theme.good)
              .monospacedDigit()
          }
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
        } else {
          Text(statusLabel)
            .kitText(11)
            .foregroundStyle(theme.fg3)
            .monospacedDigit()
        }
      }

      Capsule()
        .fill(theme.surfaceHi)
        .frame(height: 5)
        .overlay(alignment: .leading) {
          GeometryReader { box in
            Capsule()
              .fill(snapshot.allReady ? theme.good : theme.accentText)
              .frame(width: box.size.width * snapshot.fraction)
              .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: snapshot.fraction)
          }
        }
        .clipShape(Capsule())
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityValue(snapshot.allReady ? (snapshot.totalBytes > 0 ? "Complete, \(q3FileSizeLabel(snapshot.totalBytes))" : "Found") : statusLabel)
  }
}

private struct Q3NativeFooter: View {
  @Environment(\.theme) private var theme

  var body: some View {
    Text(Q3NativeArt.unofficial)
      .kitText(11, line: 15)
      .foregroundStyle(theme.fg3)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}
