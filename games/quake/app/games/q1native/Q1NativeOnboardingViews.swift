import AppKit
import SwiftUI

private enum Q1NativeMetrics {
  static let width: CGFloat = 760
  static let headerHeight: CGFloat = 176
  static let side: CGFloat = 24
  static let columnSpacing: CGFloat = 20
  static let columnWidth: CGFloat = (width - side * 2 - columnSpacing) / 2
}

private struct Q1NativeHeader: View {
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
            colors: [Color(rgba: 0x261810FF), Color(rgba: 0x18110DFF), theme.bg],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
          RadialGradient(
            colors: [theme.accent.opacity(0.32), Color.clear],
            center: UnitPoint(x: 0.56, y: 0.44),
            startRadius: 16,
            endRadius: 340
          )
        }
        .frame(width: Q1NativeMetrics.width, height: Q1NativeMetrics.headerHeight)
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
    .frame(width: Q1NativeMetrics.width, height: Q1NativeMetrics.headerHeight, alignment: .topLeading)
    .clipped()
  }
}

private struct Q1NativeWindow<Content: View>: View {
  let art: HeaderArt
  @ViewBuilder let content: () -> Content
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(spacing: 0) {
      Q1NativeHeader(art: art)
      VStack(alignment: .leading, spacing: 14) {
        content()
      }
      .padding(EdgeInsets(top: 12, leading: Q1NativeMetrics.side, bottom: 16, trailing: Q1NativeMetrics.side))
      .frame(width: Q1NativeMetrics.width, alignment: .leading)
    }
    .frame(width: Q1NativeMetrics.width)
    .background(theme.bg)
    .foregroundStyle(theme.fg)
  }
}

private struct Q1NativeWindowLevel: NSViewRepresentable {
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

struct Q1NativeOnboardingWindow: View {
  @ObservedObject var model: Q1NativeOnboardingModel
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
    Q1NativeWindow(art: Q1NativeArt.header) {
      Group {
        switch model.phase {
        case .choices:
          Q1NativeChoicesView(model: model)
            .transition(phaseTransition)
        case .depotGuide:
          Q1NativeDepotGuideView(model: model)
            .transition(phaseTransition)
        }
      }
      .animation(phaseAnimation, value: model.phase)

      Q1NativeFooter()
    }
    .background(
      Q1NativeWindowLevel(floating: model.isDepotGuide)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    )
    .theme(.q1Native)
  }
}

private struct Q1NativeHover<Content: View>: View {
  @State private var over = false
  @ViewBuilder let content: (Bool) -> Content

  var body: some View {
    content(over).onHover { over = $0 }
  }
}

private struct Q1NativeSecondaryButtonStyle: ButtonStyle {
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
    return Q1NativeHover { over in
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

private struct Q1NativeSecondaryButton: View {
  let title: String
  var icon: String? = nil
  var iconColor: Color? = nil
  var textColor: Color? = nil
  var size: Q1NativeSecondaryButtonStyle.Size = .large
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
    .buttonStyle(Q1NativeSecondaryButtonStyle(size: size, fullWidth: fullWidth))
    .accessibilityLabel(accessibilityName ?? title)
  }
}

private struct Q1NativeSegmented<Value: Hashable>: View {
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
            .padding(.horizontal, 8)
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

private struct Q1NativeBusyStatus: View {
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

private struct Q1NativeStepMarker: View {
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

private struct Q1NativePathLine: View {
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

private struct Q1NativeHeaderBadge: View {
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

private struct Q1NativeSectionHeader<Trailing: View>: View {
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

private extension Q1NativeSectionHeader where Trailing == EmptyView {
  init(title: String) {
    self.init(title: title) { EmptyView() }
  }
}

private struct Q1NativeSettingRow<Control: View>: View {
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

private struct Q1NativeChoiceRow<Status: View>: View {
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
            Q1NativePathLine(path: path)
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

struct Q1NativeChoicesView: View {
  @ObservedObject var model: Q1NativeOnboardingModel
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

  private var busyLabel: String {
    if model.busyState == "use-free" || model.playing == .free {
      return "Downloading nQuake…"
    }
    return "Copying Game Files…"
  }

  private var playButtonTitle: String {
    if model.playsAtOnce { return "Play" }
    if model.choice == .free && !model.freeReady { return "Download & Play" }
    return "Import & Play"
  }

  var body: some View {
    HStack(alignment: .top, spacing: Q1NativeMetrics.columnSpacing) {
      VStack(alignment: .leading, spacing: 12) {
        gameFilesSection
        configSection
      }
      .frame(width: Q1NativeMetrics.columnWidth, alignment: .leading)

      VStack(alignment: .leading, spacing: 12) {
        launchOptionsSection
        actionArea
      }
      .frame(width: Q1NativeMetrics.columnWidth, alignment: .leading)
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.autoCloned)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.importedConfigFrom)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.configNotice)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.canPlaySelected)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.steamApp)
  }

  private var gameFilesSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      Q1NativeSectionHeader(title: "GAME FILES") {
        if model.autoCloned {
          Q1NativeHeaderBadge(title: "Ready")
        }
      }
      Panel {
        depotRow
        if model.steamInstallFound || model.readyOn == .steam {
          steamInstallRow
        }
        folderRow
        freeRow
      }
    }
  }

  private var depotRow: some View {
    let depotErr = model.status["depot_message"] ?? ""
    let isProblem = !depotErr.isEmpty && model.depotState != "downloading"
    return Q1NativeChoiceRow(
      title: model.readyOn == .depot ? (model.inUseLabel ?? "Steam (macOS)") : "Steam (macOS)",
      detail: depotDetail,
      problem: isProblem,
      path: model.depotDisplayPath,
      selected: model.choice == .depot,
      select: { model.select(.depot) }
    ) {
      if model.inUse == .depot {
        ChoiceMark(text: "In use")
      } else if model.depotFound {
        ChoiceMark(text: "Found")
      } else if model.depotState == "downloading" {
        Text("\(model.depotPaks) of 2")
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
      return "Full game files ready."
    }
    if model.depotFound {
      return "Ready in your Steam library."
    }
    if model.depotState == "downloading" {
      return "Steam is downloading Quake."
    }
    return "Download Quake with your Mac Steam app."
  }

  private var steamInstallRow: some View {
    Q1NativeChoiceRow(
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
      return "Full game files ready."
    }
    return "Found on this Mac. Ready to copy."
  }

  private var folderRow: some View {
    Q1NativeChoiceRow(
      title: model.readyOn == .folder && model.looked == nil
        ? (model.inUseLabel ?? "Existing Quake folder")
        : "Existing Quake folder",
      detail: folderDetail,
      problem: model.folderState == "missing",
      path: model.folderDisplayPath,
      detailBadge: model.inUse == .folder ? "In use" : nil,
      selected: model.choice == .folder,
      select: { model.select(.folder) }
    ) {
      Q1NativeSecondaryButton(title: "Choose…", size: .small) {
        model.chooseFolder()
      }
    }
  }

  private var folderDetail: String {
    switch model.folderState {
    case "ok":
      return "Full game pak1.pak found."
    case "importing":
      return "Copying game files…"
    case "missing":
      return model.folderMessage.isEmpty ? "No pak1.pak in that folder." : model.folderMessage
    default:
      return "Pick a Quake folder or pak1.pak from another computer."
    }
  }

  private var freeRow: some View {
    Q1NativeChoiceRow(
      title: "nQuake Free (Shareware)",
      detail: freeDetail,
      problem: model.freeState == "failed",
      selected: model.choice == .free,
      select: { model.select(.free) }
    ) {
      if model.inUse == .free {
        ChoiceMark(text: "In use")
      } else if model.freeReady {
        ChoiceMark(text: "Ready")
      } else if model.freeState == "downloading" {
        Text("Downloading…")
          .kitText(12, .medium)
          .foregroundStyle(theme.fg2)
      }
    }
  }

  private var freeDetail: String {
    if !model.freeMessage.isEmpty { return model.freeMessage }
    if model.inUse == .free {
      return "Episode one and online QuakeWorld ready."
    }
    if model.freeReady {
      return "Shareware episode and online QuakeWorld."
    }
    if model.freeState == "downloading" {
      return "Downloading nQuake shareware files…"
    }
    return "Free. Episode one and online QuakeWorld play."
  }

  private var configSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      Q1NativeSectionHeader(title: "CONFIG") {
        if let notice = model.configNotice {
          Q1NativeHeaderBadge(title: notice)
        } else if model.importedConfigFrom != nil {
          Q1NativeHeaderBadge(title: "Imported")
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

  private var configCurrentRow: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .center, spacing: 8) {
        Text("Player config")
          .kitDisplay(16, tracking: 0.6)
          .foregroundStyle(theme.fg)
          .lineLimit(1)
        Spacer(minLength: 4)
        Q1NativeSecondaryButton(title: "Open Folder", size: .small) {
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
        Q1NativePathLine(path: displayPath)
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
      return "Saved in your ezQuake config folder."
    }
    return "Using clean default config."
  }

  private var configActionsRow: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Q1NativeSecondaryButton(
          title: model.applyingDefaults ? "Applying…" : "Pro Defaults",
          size: .small,
          fullWidth: true,
          accessibilityName: "Apply Pro Defaults"
        ) {
          model.applyProDefaults()
        }
        .disabled(!model.canApplyDefaults)

        Q1NativeSecondaryButton(
          title: model.importingConfig ? "Importing…" : "Import…",
          size: .small,
          fullWidth: true,
          accessibilityName: "Import Config Folder"
        ) {
          model.chooseConfigFolder()
        }
        .disabled(model.isConfigBusy || isBusy || !model.loaded)
      }
      Text("Pro Defaults sets the smackdown ruleset, 77 Hz independent physics + competitive netcode, FOV 110, crisp graphics, and bright-green fullbright enemies (r_enemyskincolor \"0 255 0\" + r_skincolormode 5) without changing your personal binds, sensitivity, or own model.")
        .kitText(12, line: 16)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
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
        Q1NativeSecondaryButton(
          title: model.importingConfig ? "Importing…" : "Import Config",
          size: .small
        ) {
          model.importDetectedConfig()
        }
        .disabled(model.isConfigBusy || isBusy)
        .fixedSize()
      }
      Text(countText)
        .kitText(12, line: 16)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
      Q1NativePathLine(path: path)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }

  private var launchOptionsSection: some View {
    let fpsBinding = Binding<Q1NativeFrameCap>(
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
      Q1NativeSectionHeader(title: "LAUNCH OPTIONS")
      Panel {
        VStack(alignment: .leading, spacing: 6) {
          HStack(alignment: .center, spacing: 10) {
            Text("FPS cap")
              .kitDisplay(16, tracking: 0.6)
              .foregroundStyle(theme.fg)
              .lineLimit(1)
            Spacer(minLength: 4)
            Q1NativeSegmented(
              name: "FPS cap",
              options: Q1NativeFrameCap.allCases.map {
                Q1NativeSegmented<Q1NativeFrameCap>.Option(label: $0.label, value: $0)
              },
              selection: fpsBinding
            )
            .disabled(controlsDisabled)
            .fixedSize()
          }
          Text("QuakeWorld physics lock to the server's 77 Hz tick via cl_independentPhysics 1; FPS cap controls rendering only.")
            .kitText(12, line: 16)
            .foregroundStyle(theme.fg3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)

        Q1NativeSettingRow(title: "Metal Performance HUD") {
          Toggle("Metal Performance HUD", isOn: hudBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        Q1NativeSettingRow(
          title: "Skip launcher on startup",
          hint: "Hold Option when opening to show this window."
        ) {
          Toggle("Skip launcher on startup", isOn: skipBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        Q1NativeSettingRow(
          title: "Debug logging",
          hint: "Saves detailed frame stats for bug reports; slight FPS cost."
        ) {
          Toggle("Debug logging", isOn: debugBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        Q1NativeSettingRow(
          title: "Diagnostic logs",
          hint: "Saves a redacted zip for bug reports."
        ) {
          Q1NativeSecondaryButton(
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

  @ViewBuilder
  private var actionArea: some View {
    VStack(alignment: .leading, spacing: 10) {
      if isBusy {
        Q1NativeBusyStatus(label: busyLabel)
        if let progress = model.importProgress {
          ProgressAmount(done: progress.done, total: progress.total)
        }
      } else if primaryIsGetSteam {
        PrimaryButton(title: "Get Steam", icon: .external) {
          model.openGetSteam()
        }
        .keyboardShortcut(.defaultAction)

        Q1NativeSecondaryButton(title: "Open Download Guide", size: .large, fullWidth: true) {
          model.startSteamDepotGuide()
        }
      } else if needsDepotDownload {
        PrimaryButton(title: "Download via macOS Steam", icon: .download) {
          model.startSteamDepotGuide()
        }
        .keyboardShortcut(.defaultAction)
      } else {
        PrimaryButton(title: playButtonTitle, icon: .play) {
          model.play()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!model.canPlaySelected || model.isConfigBusy)
      }

      if let problem = model.problem {
        ProblemLine(message: problem)
      }
    }
  }
}

struct Q1NativeDepotGuideView: View {
  @ObservedObject var model: Q1NativeOnboardingModel
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var smoothAnimation: Animation? {
    reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)
  }

  private var copyStepTitle: String {
    if model.using {
      return "Copying game files…"
    }
    if model.autoCloned {
      return "Game files ready"
    }
    return "Copy files into Quake Native"
  }

  var body: some View {
    let snap = model.depotSnapshot
    let downloadingStepState: StepState = model.using || snap.allReady ? .done : .current
    let copyStepState: StepState = model.using ? .current : (model.autoCloned ? .done : .pending)

    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 3) {
        Text("DOWNLOAD VIA MACOS STEAM")
          .kitDisplay(19, tracking: 1.2)
          .foregroundStyle(theme.fg)
          .accessibilityAddTraits(.isHeader)
        Text("Click Steam's console, press ⌘V and Enter. This window stays on top and prepares the files automatically.")
          .kitText(12, line: 17)
          .foregroundStyle(theme.fg3)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack(alignment: .top, spacing: Q1NativeMetrics.columnSpacing) {
        VStack(alignment: .leading, spacing: 12) {
          Panel {
            VStack(alignment: .leading, spacing: 10) {
              HStack(alignment: .center, spacing: 10) {
                Q1NativeStepMarker(state: .done)
                Text("Press ⌘V and Enter in Steam's console")
                  .kitDisplay(16, tracking: 0.6)
                  .foregroundStyle(theme.fg)
                  .lineLimit(1)
                  .minimumScaleFactor(0.85)
              }

              HStack(spacing: 8) {
                Text(Q1NativeArt.depotCommand)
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

                Q1NativeSecondaryButton(
                  title: model.copiedFeedback ? "Copied" : "Copy",
                  icon: model.copiedFeedback ? "checkmark.circle.fill" : "doc.on.doc",
                  iconColor: model.copiedFeedback ? theme.good : theme.fg2,
                  textColor: model.copiedFeedback ? theme.good : theme.fg,
                  size: .small,
                  accessibilityName: "Copy download command"
                ) {
                  model.copyDepotCommand()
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
            if snap.allReady && !model.using {
              LinkButton(title: "Retry Import") {
                model.retryDepotImport()
              }
            }
          }

          if model.using {
            Q1NativeBusyStatus(label: "Copying Game Files…")
          } else {
            Q1NativeSecondaryButton(title: "Back", size: .large, fullWidth: true) {
              model.cancelDepotGuide()
            }
          }
        }
        .frame(width: Q1NativeMetrics.columnWidth, alignment: .leading)

        Panel {
          VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
              Q1NativeStepMarker(state: downloadingStepState)
              Text(snap.allReady ? "All files downloaded" : "Waiting for Steam download")
                .kitDisplay(16, tracking: 0.6)
                .foregroundStyle(theme.fg)
                .lineLimit(1)
            }

            Q1NativePakGroupProgressRow(
              name: "id1/pak0.pak & pak1.pak",
              snapshot: snap
            )
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 12)
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snap.validPaks)
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snap.totalBytes)

          VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
              Q1NativeStepMarker(state: copyStepState)
              Text(copyStepTitle)
                .kitDisplay(16, tracking: 0.6)
                .foregroundStyle(copyStepState == .pending ? theme.fg2 : theme.fg)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            if model.using, let progress = model.importProgress {
              ProgressAmount(done: progress.done, total: progress.total)
                .padding(.leading, 28)
            } else if model.using {
              Text("Preparing game files…")
                .kitText(12)
                .foregroundStyle(theme.fg3)
                .lineLimit(1)
                .padding(.leading, 28)
            } else if !model.autoCloned {
              Text("Runs automatically once both files finish.")
                .kitText(12)
                .foregroundStyle(theme.fg3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 28)
            }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 11)
        }
        .frame(width: Q1NativeMetrics.columnWidth, alignment: .leading)
      }
    }
  }
}

private func q1FileSizeLabel(_ bytes: Int64) -> String {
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

private struct Q1NativePakGroupProgressRow: View {
  let name: String
  let snapshot: Q1NativeDepotSnapshot
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var statusLabel: String {
    if snapshot.allReady {
      return q1FileSizeLabel(snapshot.totalBytes)
    }
    if snapshot.hasTempFiles {
      return "Downloading…"
    }
    if snapshot.filesReady {
      return "Verifying…"
    }
    if snapshot.presentPaks > 0 {
      return "\(snapshot.validPaks) of \(snapshot.expectedPaks) files"
    }
    return "Waiting for Steam…"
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
    .accessibilityValue(snapshot.allReady ? (snapshot.totalBytes > 0 ? "Complete, \(q1FileSizeLabel(snapshot.totalBytes))" : "Found") : statusLabel)
  }
}

private struct Q1NativeFooter: View {
  @Environment(\.theme) private var theme

  var body: some View {
    LauncherFooter(text: Q1NativeArt.unofficial) {
      if let available = Q1NativeUpdates.availableVersion {
        Button("Update \(available)") {
          Q1NativeUpdates.checkNow()
        }
        .buttonStyle(.plain)
        .kitText(11, .medium)
        .foregroundStyle(theme.accentText)
      } else if Q1NativeUpdates.hasFeed {
        Button("Check for Updates") {
          Q1NativeUpdates.checkNow()
        }
        .buttonStyle(.plain)
        .kitText(11, .medium)
        .foregroundStyle(theme.fg2)
      }
    }
  }
}
