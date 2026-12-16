import AppKit
import SwiftUI

private enum QLNativeMetrics {
  static let width: CGFloat = 760
  static let headerHeight: CGFloat = 176
  static let side: CGFloat = 24
  static let columnSpacing: CGFloat = 20
  static let columnWidth: CGFloat = (width - side * 2 - columnSpacing) / 2
}

private struct QLNativeHeader: View {
  let art: HeaderArt
  @Environment(\.theme) private var theme
  @Environment(\.kitChrome) private var chrome

  var body: some View {
    ZStack(alignment: .topLeading) {
      ArtView(art: art.hero)
      LinearGradient(stops: [
        .init(color: Color(rgba: 0x00000066), location: 0),
        .init(color: theme.bgClear, location: 0.30),
        .init(color: theme.bgVeil, location: 0.72),
        .init(color: theme.bg, location: 1),
      ], startPoint: .top, endPoint: .bottom)
      if chrome == .picture {
        TrafficLights().offset(x: 16, y: 16)
      }
      ArtView(art: art.logo)
        .offset(x: art.logo.box.minX, y: art.logo.box.minY)
        .accessibilityHidden(false)
        .accessibilityLabel(art.name)
        .accessibilityAddTraits(.isHeader)
    }
    .frame(width: QLNativeMetrics.width, height: QLNativeMetrics.headerHeight, alignment: .topLeading)
    .clipped()
  }
}

private struct QLNativeWindow<Content: View>: View {
  let art: HeaderArt
  @ViewBuilder let content: () -> Content
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(spacing: 0) {
      QLNativeHeader(art: art)
      VStack(alignment: .leading, spacing: 14) {
        content()
      }
      .padding(EdgeInsets(top: 12, leading: QLNativeMetrics.side, bottom: 16, trailing: QLNativeMetrics.side))
      .frame(width: QLNativeMetrics.width, alignment: .leading)
    }
    .frame(width: QLNativeMetrics.width)
    .background(theme.bg)
    .foregroundStyle(theme.fg)
  }
}

private struct QLNativeWindowLevel: NSViewRepresentable {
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

struct QLNativeOnboardingWindow: View {
  @ObservedObject var model: QLNativeOnboardingModel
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
    QLNativeWindow(art: QLNativeArt.header) {
      Group {
        switch model.phase {
        case .choices:
          QLNativeChoicesView(model: model)
            .transition(phaseTransition)
        case .depotGuide:
          QLNativeDepotGuideView(model: model)
            .transition(phaseTransition)
        case .steamPrompt:
          QLNativeSteamPromptView(model: model)
            .transition(phaseTransition)
        }
      }
      .animation(phaseAnimation, value: model.phase)

      QLNativeFooter()
    }
    .background(
      QLNativeWindowLevel(floating: model.phase == .depotGuide)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    )
    .theme(.ql)
  }
}

private struct QLNativeHover<Content: View>: View {
  @State private var over = false
  @ViewBuilder let content: (Bool) -> Content

  var body: some View {
    content(over).onHover { over = $0 }
  }
}

private struct QLNativeSecondaryButtonStyle: ButtonStyle {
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
    return QLNativeHover { over in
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

private struct QLNativeSecondaryButton: View {
  let title: String
  var icon: String? = nil
  var iconColor: Color? = nil
  var textColor: Color? = nil
  var size: QLNativeSecondaryButtonStyle.Size = .large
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
    .buttonStyle(QLNativeSecondaryButtonStyle(size: size, fullWidth: fullWidth))
    .accessibilityLabel(accessibilityName ?? title)
  }
}

private struct QLNativeBusyStatus: View {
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

private struct QLNativeStepMarker: View {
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

private struct QLNativePathLine: View {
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

private struct QLNativeHeaderBadge: View {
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

private struct QLNativeSectionHeader<Trailing: View>: View {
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

private extension QLNativeSectionHeader where Trailing == EmptyView {
  init(title: String) {
    self.init(title: title) { EmptyView() }
  }
}

private struct QLNativeSettingRow<Control: View>: View {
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
    .padding(.vertical, 10)
  }
}

private struct QLNativeChoiceRow<Status: View>: View {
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
            QLNativePathLine(path: path)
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

struct QLNativeChoicesView: View {
  @ObservedObject var model: QLNativeOnboardingModel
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

  private var showSteamStatusStrip: Bool {
    model.canPlaySelected || model.readyOn != nil || model.steamApp == .absent
  }

  var body: some View {
    HStack(alignment: .top, spacing: QLNativeMetrics.columnSpacing) {
      VStack(alignment: .leading, spacing: 12) {
        gameFilesSection
        configSection
      }
      .frame(width: QLNativeMetrics.columnWidth, alignment: .leading)

      VStack(alignment: .leading, spacing: 12) {
        launchOptionsSection

        if showSteamStatusStrip {
          QLNativeSteamStatusStrip(
            model: model,
            showAction: !primaryIsGetSteam,
            absentSubtitle: primaryIsGetSteam ? "Needed to download Quake Live" : "Offline play still works"
          )
          .transition(.opacity)
        }

        actionArea
      }
      .frame(width: QLNativeMetrics.columnWidth, alignment: .leading)
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.autoCloned)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.importedConfigFrom)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.canPlaySelected)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.steamApp)
  }

  private var gameFilesSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      QLNativeSectionHeader(title: "GAME FILES") {
        if model.autoCloned {
          QLNativeHeaderBadge(title: "Ready")
        }
      }
      Panel {
        depotRow
        if model.bottleFound || model.readyOn == .steam {
          bottleRow
        }
        folderRow
      }
    }
  }

  private var depotRow: some View {
    QLNativeChoiceRow(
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
        Text("\(megabytes(Int64(model.status["depot_pak_bytes"] ?? "0") ?? 0)) MB")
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
      return model.dataHasBinPk3
        ? "Game files ready."
        : "Game files ready (offline only; bin.pk3 needed for online servers)."
    }
    if model.depotFound {
      return "Ready in your Steam library."
    }
    if model.depotState == "downloading" {
      return "Steam is downloading Quake Live."
    }
    return "Download Quake Live with your Mac Steam app."
  }

  private var bottleRow: some View {
    QLNativeChoiceRow(
      title: model.bottleSourceLabel,
      detail: bottleDetail,
      problem: !(model.status["steam_message"] ?? "").isEmpty,
      path: model.bottleDisplayPath,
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

  private var bottleDetail: String {
    let err = model.status["steam_message"] ?? ""
    if !err.isEmpty { return err }
    if model.inUse == .steam {
      return model.dataHasBinPk3
        ? "Game files ready."
        : "Game files ready (offline only; bin.pk3 needed for online servers)."
    }
    return "Found on this Mac. Ready to copy."
  }

  private var folderRow: some View {
    QLNativeChoiceRow(
      title: model.readyOn == .folder && model.looked == nil
        ? (model.inUseLabel ?? "Existing Quake Live folder")
        : "Existing Quake Live folder",
      detail: folderDetail,
      problem: model.folderState == "missing",
      path: model.folderDisplayPath,
      detailBadge: model.inUse == .folder ? "In use" : nil,
      selected: model.choice == .folder,
      select: { model.select(.folder) }
    ) {
      QLNativeSecondaryButton(title: "Choose…", size: .small) {
        model.chooseFolder()
      }
    }
  }

  private var folderDetail: String {
    switch model.folderState {
    case "ok":
      return model.folderHasBinPk3
        ? "Game files found."
        : "Game files found (offline only; bin.pk3 needed for online servers)."
    case "importing":
      return "Copying game files…"
    case "missing":
      return model.folderMessage.isEmpty ? "No pak00.pk3 in that folder." : model.folderMessage
    default:
      return "Pick a Quake Live folder or pak00.pk3 from another computer."
    }
  }

  private var configSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      QLNativeSectionHeader(title: "CONFIG") {
        if model.importedConfigFrom != nil {
          QLNativeHeaderBadge(title: "Imported")
        }
      }
      Panel {
        configCurrentRow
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
        QLNativeSecondaryButton(title: "Open Folder", size: .small) {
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
        QLNativePathLine(path: displayPath)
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
      return "Saved in your Quake Live config folder."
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
        QLNativeSecondaryButton(
          title: model.importingConfig ? "Importing…" : "Import Config",
          size: .small
        ) {
          model.importDetectedConfig()
        }
        .disabled(model.importingConfig || model.fetching || model.playing != nil)
        .fixedSize()
      }
      Text(model.homeConfigPresent ? "\(countText) Import backs up your current config before replacing it." : countText)
        .kitText(12, line: 16)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
      QLNativePathLine(path: path)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }

  private var launchOptionsSection: some View {
    let fpsBinding = Binding<QLNativeFrameCap>(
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
    let controlsDisabled = !model.loaded || model.fetching || model.playing != nil

    return VStack(alignment: .leading, spacing: 6) {
      QLNativeSectionHeader(title: "LAUNCH OPTIONS")
      Panel {
        QLNativeSettingRow(title: "Frame cap") {
          Segmented(
            name: "Frame cap",
            options: QLNativeFrameCap.allCases.map { Segmented<QLNativeFrameCap>.Option(label: $0.label, value: $0) },
            selection: fpsBinding
          )
          .disabled(controlsDisabled)
        }

        QLNativeSettingRow(title: "Metal Performance HUD") {
          Toggle("Metal Performance HUD", isOn: hudBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        QLNativeSettingRow(
          title: "Skip launcher on startup",
          hint: "Hold Option when opening to show this window."
        ) {
          Toggle("Skip launcher on startup", isOn: skipBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        QLNativeSettingRow(
          title: "Debug logging",
          hint: "Saves detailed frame stats for bug reports; slight FPS cost."
        ) {
          Toggle("Debug logging", isOn: debugBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        QLNativeSettingRow(
          title: "Diagnostic logs",
          hint: "Saves a redacted zip for bug reports."
        ) {
          QLNativeSecondaryButton(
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
        QLNativeBusyStatus(label: "Copying Game Files…")
        if let progress = model.importProgress {
          ProgressAmount(done: progress.done, total: progress.total)
        }
      } else if primaryIsGetSteam {
        PrimaryButton(title: "Get Steam", icon: .external) {
          model.openGetSteam()
        }
        .keyboardShortcut(.defaultAction)

        QLNativeSecondaryButton(title: "Open Download Guide", size: .large, fullWidth: true) {
          model.startSteamDepotGuide()
        }
      } else if needsDepotDownload {
        PrimaryButton(title: "Download via macOS Steam", icon: .download) {
          model.startSteamDepotGuide()
        }
        .keyboardShortcut(.defaultAction)
      } else {
        PrimaryButton(title: model.playsAtOnce ? "Play" : "Import & Play", icon: .play) {
          model.play()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!model.canPlaySelected || model.importingConfig)
      }

      if let problem = model.problem {
        ProblemLine(message: problem)
      }
    }
  }
}

struct QLNativeDepotGuideView: View {
  @ObservedObject var model: QLNativeOnboardingModel
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var smoothAnimation: Animation? {
    reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)
  }

  private var copyStepTitle: String {
    if model.using { return "Copying game files…" }
    if model.autoCloned { return "Game files ready" }
    return "Copy files into Quake Live Native"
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

      HStack(alignment: .top, spacing: QLNativeMetrics.columnSpacing) {
        VStack(alignment: .leading, spacing: 12) {
          Panel {
            VStack(alignment: .leading, spacing: 10) {
              HStack(alignment: .center, spacing: 10) {
                QLNativeStepMarker(state: .done)
                Text("Press ⌘V and Enter in Steam's console")
                  .kitDisplay(16, tracking: 0.6)
                  .foregroundStyle(theme.fg)
                  .lineLimit(1)
                  .minimumScaleFactor(0.85)
              }

              HStack(spacing: 8) {
                Text(QLNativeArt.depotCommand)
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

                QLNativeSecondaryButton(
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
          }

          if model.using {
            QLNativeBusyStatus(label: "Copying Game Files…")
          } else {
            QLNativeSecondaryButton(title: "Back", size: .large, fullWidth: true) {
              model.cancelDepotGuide()
            }
          }
        }
        .frame(width: QLNativeMetrics.columnWidth, alignment: .leading)

        Panel {
          VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
              QLNativeStepMarker(state: downloadingStepState)
              Text(snap.allReady ? "All files downloaded" : "Waiting for Steam download")
                .kitDisplay(16, tracking: 0.6)
                .foregroundStyle(theme.fg)
                .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 8) {
              QLNativeFileProgressRow(
                name: "baseq3/pak00.pk3",
                done: snap.pakBytes,
                total: snap.pakExpected,
                ready: snap.pakReady,
                waitingLabel: snap.pakBytes > 0 && !snap.pakReady && snap.pakBytes == snap.pakExpected
                  ? "Verifying…"
                  : "Waiting for Steam…"
              )

              QLNativeFileProgressRow(
                name: "baseq3/bin.pk3",
                done: snap.binPk3Bytes,
                total: snap.binPk3Ready ? snap.binPk3Bytes : QLNativeArt.expectedBinPk3Size,
                ready: snap.binPk3Ready,
                waitingLabel: snap.binPk3Bytes > 0 && !snap.binPk3Ready
                  ? "Verifying…"
                  : "Waiting for Steam…"
              )

              QLNativeFileProgressRow(
                name: "web.pak",
                done: snap.webPakBytes,
                total: snap.webPakReady ? snap.webPakBytes : QLNativeArt.expectedWebPakSize,
                ready: snap.webPakReady,
                waitingLabel: snap.webPakBytes > 0 && !snap.webPakReady
                  ? "Finishing write…"
                  : "Waiting for Steam…"
              )

              if snap.pakReady && !snap.allReady && snap.pakOnlyStableSeconds >= 10 {
                HStack(alignment: .center, spacing: 8) {
                  Text(partialWaitingMessage(for: snap))
                    .kitText(11, line: 15)
                    .foregroundStyle(theme.fg3)
                    .fixedSize(horizontal: false, vertical: true)
                  Spacer(minLength: 0)
                  QLNativeSecondaryButton(title: "Import Anyway", size: .small) {
                    model.importDepotAvailable()
                  }
                  .fixedSize()
                }
                .padding(.top, 2)
                .transition(.opacity)
              }
            }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 12)
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snap.pakBytes)
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snap.binPk3Bytes)
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snap.webPakBytes)

          VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
              QLNativeStepMarker(state: copyStepState)
              Text(copyStepTitle)
                .kitDisplay(16, tracking: 0.6)
                .foregroundStyle(copyStepState == .pending ? theme.fg2 : theme.fg)
                .lineLimit(1)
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
              Text("Runs automatically once all three files finish.")
                .kitText(12)
                .foregroundStyle(theme.fg3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 28)
            }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 11)
        }
        .frame(width: QLNativeMetrics.columnWidth, alignment: .leading)
      }
    }
  }

  private func partialWaitingMessage(for snap: QLNativeDepotSnapshot) -> String {
    if !snap.binPk3Ready && !snap.webPakReady {
      return "pak00.pk3 is ready; bin.pk3 and web.pak have not appeared yet (online servers need bin.pk3)."
    }
    if !snap.binPk3Ready {
      return "pak00.pk3 and web.pak are ready; bin.pk3 has not appeared yet (online servers need bin.pk3)."
    }
    return "pak00.pk3 and bin.pk3 are ready; web.pak has not appeared yet."
  }
}

private func fileSizeLabel(_ bytes: Int64) -> String {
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

private struct QLNativeFileProgressRow: View {
  let name: String
  let done: Int64
  let total: Int64
  let ready: Bool
  let waitingLabel: String
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var fraction: Double {
    if ready { return 1 }
    guard total > 0, done > 0 else { return 0 }
    return min(max(Double(done) / Double(total), 0.02), 0.98)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Text(name)
          .font(.system(size: 12, weight: .medium, design: .monospaced))
          .foregroundStyle(ready ? theme.fg : theme.fg2)
          .lineLimit(1)
        Spacer(minLength: 0)
        if ready {
          HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(theme.good)
              .accessibilityHidden(true)
            Text(fileSizeLabel(done))
              .kitText(11, .medium)
              .foregroundStyle(theme.good)
              .monospacedDigit()
          }
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
        } else if done > 0 && done >= total {
          Text(waitingLabel)
            .kitText(11)
            .foregroundStyle(theme.fg3)
        } else if done > 0 {
          Text("\(fileSizeLabel(done)) of \(fileSizeLabel(total))")
            .kitText(11)
            .foregroundStyle(theme.fg3)
            .monospacedDigit()
        } else {
          Text(waitingLabel)
            .kitText(11)
            .foregroundStyle(theme.fg3)
        }
      }

      Capsule()
        .fill(theme.surfaceHi)
        .frame(height: 5)
        .overlay(alignment: .leading) {
          GeometryReader { box in
            Capsule()
              .fill(ready ? theme.good : theme.accentText)
              .frame(width: box.size.width * fraction)
              .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
          }
        }
        .clipShape(Capsule())
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityValue(ready ? "Complete, \(fileSizeLabel(done))" : done > 0 ? "\(fileSizeLabel(done)) of \(fileSizeLabel(total))" : waitingLabel)
  }
}

private struct QLNativeSteamStatusStrip: View {
  @ObservedObject var model: QLNativeOnboardingModel
  var showAction = true
  var absentSubtitle = "Offline play still works"
  @Environment(\.theme) private var theme

  var body: some View {
    HStack(alignment: .center, spacing: 8) {
      StatusDot(color: dotColor, size: 7)
      VStack(alignment: .leading, spacing: 1) {
        Text(title)
          .kitText(12, .medium)
          .foregroundStyle(model.steamApp == .running ? theme.fg2 : theme.fg)
          .lineLimit(1)
        if let subtitle {
          Text(subtitle)
            .kitText(11, line: 14)
            .foregroundStyle(theme.fg3)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if showAction {
        if model.steamApp == .absent {
          QLNativeSecondaryButton(title: "Get Steam", size: .small) {
            model.openGetSteam()
          }
          .fixedSize()
        } else if model.steamApp == .stopped {
          QLNativeSecondaryButton(title: model.openingSteam ? "Starting…" : "Open Steam", size: .small) {
            model.triggerOpenSteam()
          }
          .disabled(model.openingSteam)
          .fixedSize()
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 9)
    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.bgRaised))
    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
  }

  private var dotColor: Color {
    switch model.steamApp {
    case .running: return theme.good
    case .stopped: return theme.warning
    case .absent: return theme.fg3
    }
  }

  private var title: String {
    switch model.steamApp {
    case .running: return "Steam is running"
    case .stopped: return "Steam isn't running"
    case .absent: return "Steam isn't installed"
    }
  }

  private var subtitle: String? {
    switch model.steamApp {
    case .running: return nil
    case .stopped: return "Needed for online play"
    case .absent: return absentSubtitle
    }
  }
}

struct QLNativeSteamPromptView: View {
  @ObservedObject var model: QLNativeOnboardingModel
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(alignment: .top, spacing: QLNativeMetrics.columnSpacing) {
      Panel {
        HStack(alignment: .top, spacing: 12) {
          ZStack {
            Circle()
              .fill((model.steamApp == .running ? theme.good : theme.warning).opacity(0.16))
              .frame(width: 30, height: 30)
            Image(systemName: model.steamApp == .running ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(model.steamApp == .running ? theme.good : theme.warning)
              .accessibilityHidden(true)
          }

          VStack(alignment: .leading, spacing: 4) {
            Text(promptTitle.uppercased())
              .kitDisplay(18, tracking: 1.0)
              .foregroundStyle(theme.fg)
              .accessibilityAddTraits(.isHeader)
            Text(promptBody)
              .kitText(12, line: 17)
              .foregroundStyle(theme.fg3)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
      }
      .frame(width: QLNativeMetrics.columnWidth, alignment: .leading)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.steamApp)

      VStack(alignment: .leading, spacing: 10) {
        if model.steamApp == .running {
          PrimaryButton(title: "Play", icon: .play) {
            model.play()
          }
          .keyboardShortcut(.defaultAction)

          QLNativeSecondaryButton(title: "Back", size: .large, fullWidth: true) {
            model.dismissSteamPrompt()
          }
        } else if model.openingSteam {
          QLNativeBusyStatus(label: "Starting Steam…")
          HStack(spacing: 10) {
            QLNativeSecondaryButton(title: "Continue Offline", size: .large, fullWidth: true) {
              model.continueOffline()
            }
            QLNativeSecondaryButton(title: "Back", size: .large) {
              model.dismissSteamPrompt()
            }
            .fixedSize()
          }
        } else {
          if model.steamApp == .absent {
            PrimaryButton(title: "Get Steam", icon: .external) {
              model.openGetSteam()
            }
            .keyboardShortcut(.defaultAction)
          } else {
            PrimaryButton(title: "Open Steam", icon: .external) {
              model.triggerOpenSteam()
            }
            .keyboardShortcut(.defaultAction)
          }

          HStack(spacing: 10) {
            QLNativeSecondaryButton(title: "Continue Offline", size: .large, fullWidth: true) {
              model.continueOffline()
            }
            QLNativeSecondaryButton(title: "Back", size: .large) {
              model.dismissSteamPrompt()
            }
            .fixedSize()
          }
        }

        if let problem = model.problem {
          ProblemLine(message: problem)
        }
      }
      .frame(width: QLNativeMetrics.columnWidth, alignment: .leading)
    }
  }

  private var promptTitle: String {
    switch model.steamApp {
    case .running: return "Steam is ready"
    case .stopped: return "Steam isn't running"
    case .absent: return "Steam is not installed"
    }
  }

  private var promptBody: String {
    switch model.steamApp {
    case .running:
      return "Steam is open and ready for online Quake Live servers."
    case .stopped:
      return "Online servers need Steam open to sign in. Open Steam now, or continue offline for bot matches and demos."
    case .absent:
      return "Steam was not found in Applications. Install Steam for online play, or continue offline for bot matches and demos."
    }
  }
}

private struct QLNativeFooter: View {
  @Environment(\.theme) private var theme

  var body: some View {
    Text(QLNativeArt.unofficial)
      .kitText(11, line: 15)
      .foregroundStyle(theme.fg3)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}
