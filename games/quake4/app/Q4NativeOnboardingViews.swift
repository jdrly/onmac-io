import AppKit
import SwiftUI

private enum Q4NativeMetrics {
  static let width: CGFloat = 760
  static let headerHeight: CGFloat = 176
  static let side: CGFloat = 24
  static let columnSpacing: CGFloat = 20
  static let columnWidth: CGFloat = (width - side * 2 - columnSpacing) / 2
}

private struct Q4NativeHeader: View {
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
    .frame(width: Q4NativeMetrics.width, height: Q4NativeMetrics.headerHeight, alignment: .topLeading)
    .clipped()
  }
}

private struct Q4NativeWindow<Content: View>: View {
  let art: HeaderArt
  @ViewBuilder let content: () -> Content
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(spacing: 0) {
      Q4NativeHeader(art: art)
      VStack(alignment: .leading, spacing: 14) {
        content()
      }
      .padding(EdgeInsets(top: 12, leading: Q4NativeMetrics.side, bottom: 16, trailing: Q4NativeMetrics.side))
      .frame(width: Q4NativeMetrics.width, alignment: .leading)
    }
    .frame(width: Q4NativeMetrics.width)
    .background(theme.bg)
    .foregroundStyle(theme.fg)
  }
}

private struct Q4NativeWindowLevel: NSViewRepresentable {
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

struct Q4NativeOnboardingWindow: View {
  @ObservedObject var model: Q4NativeOnboardingModel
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
    Q4NativeWindow(art: Q4NativeArt.header) {
      Group {
        switch model.phase {
        case .choices:
          Q4NativeChoicesView(model: model)
            .transition(phaseTransition)
        case .depotGuide:
          Q4NativeDepotGuideView(model: model)
            .transition(phaseTransition)
        }
      }
      .animation(phaseAnimation, value: model.phase)

      Q4NativeFooter()
    }
    .background(
      Q4NativeWindowLevel(floating: model.phase == .depotGuide)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    )
    .theme(.q4)
  }
}

private struct Q4NativeHover<Content: View>: View {
  @State private var over = false
  @ViewBuilder let content: (Bool) -> Content

  var body: some View {
    content(over).onHover { over = $0 }
  }
}

private struct Q4NativeSecondaryButtonStyle: ButtonStyle {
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
    return Q4NativeHover { over in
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

private struct Q4NativeSecondaryButton: View {
  let title: String
  var icon: String? = nil
  var iconColor: Color? = nil
  var textColor: Color? = nil
  var size: Q4NativeSecondaryButtonStyle.Size = .large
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
    .buttonStyle(Q4NativeSecondaryButtonStyle(size: size, fullWidth: fullWidth))
    .accessibilityLabel(accessibilityName ?? title)
  }
}

private struct Q4NativeBusyStatus: View {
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

private struct Q4NativeStepMarker: View {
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

private struct Q4NativePathLine: View {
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

private struct Q4NativeHeaderBadge: View {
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

private struct Q4NativeSectionHeader<Trailing: View>: View {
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

private extension Q4NativeSectionHeader where Trailing == EmptyView {
  init(title: String) {
    self.init(title: title) { EmptyView() }
  }
}

private struct Q4NativeSettingRow<Control: View>: View {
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

private struct Q4NativeChoiceRow<Status: View>: View {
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
            Q4NativePathLine(path: path)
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

struct Q4NativeChoicesView: View {
  @ObservedObject var model: Q4NativeOnboardingModel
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

  var body: some View {
    HStack(alignment: .top, spacing: Q4NativeMetrics.columnSpacing) {
      VStack(alignment: .leading, spacing: 12) {
        gameFilesSection
        configSection
        sourceInfoSection
      }
      .frame(width: Q4NativeMetrics.columnWidth, alignment: .leading)

      VStack(alignment: .leading, spacing: 12) {
        launchOptionsSection
        actionArea
      }
      .frame(width: Q4NativeMetrics.columnWidth, alignment: .leading)
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.autoCloned)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.importedConfigFrom)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.canPlaySelected)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.steamApp)
  }

  private var gameFilesSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      Q4NativeSectionHeader(title: "GAME FILES") {
        if model.autoCloned {
          Q4NativeHeaderBadge(title: "Ready")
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
    Q4NativeChoiceRow(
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
        Text("\(model.depotCoreCount)/\(Q4NativeArt.requiredCorePakCount) paks")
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
      return model.dataHasLangPak
        ? "Retail q4base files ready."
        : "Core q4base files ready (base language archive missing)."
    }
    if model.depotFound {
      return "Ready in your Steam library."
    }
    if model.depotState == "downloading" {
      return "Steam is downloading Quake 4."
    }
    return "Download Quake 4 with your Mac Steam app."
  }

  private var bottleRow: some View {
    Q4NativeChoiceRow(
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
      return model.dataHasLangPak
        ? "Retail q4base files ready."
        : "Core q4base files ready (base language archive missing)."
    }
    return "Found on this Mac. Ready to copy."
  }

  private var folderRow: some View {
    Q4NativeChoiceRow(
      title: model.readyOn == .folder && model.looked == nil
        ? (model.inUseLabel ?? "Existing Quake 4 folder")
        : "Existing Quake 4 folder",
      detail: folderDetail,
      problem: model.folderState == "missing",
      path: model.folderDisplayPath,
      detailBadge: model.inUse == .folder ? "In use" : nil,
      selected: model.choice == .folder,
      select: { model.select(.folder) }
    ) {
      Q4NativeSecondaryButton(title: "Choose…", size: .small) {
        model.chooseFolder()
      }
    }
  }

  private var folderDetail: String {
    switch model.folderState {
    case "ok":
      return model.folderHasLangPak
        ? "Retail q4base files found."
        : "Core pak001–pak022 found (base language archive missing)."
    case "importing":
      return "Copying game files…"
    case "missing":
      return model.folderMessage.isEmpty ? "No retail q4base pak001–pak022 in that folder." : model.folderMessage
    default:
      return "Pick a Quake 4 folder, q4base folder, or pak001.pk4."
    }
  }

  private var configSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      Q4NativeSectionHeader(title: "CONFIG") {
        if model.importedConfigFrom != nil {
          Q4NativeHeaderBadge(title: "Imported")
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
      HStack(alignment: .center, spacing: 6) {
        Text("Player config")
          .kitDisplay(16, tracking: 0.6)
          .foregroundStyle(theme.fg)
          .lineLimit(1)
        Spacer(minLength: 4)
        Q4NativeSecondaryButton(
          title: model.importingConfig ? "Importing…" : "Import .cfg…",
          size: .small
        ) {
          model.chooseConfigFile()
        }
        .disabled(model.importingConfig || model.fetching || model.playing != nil)
        .fixedSize()
        Q4NativeSecondaryButton(title: "Open Folder", size: .small) {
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
        Q4NativePathLine(path: displayPath)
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
      return "Saved in your Quake 4 config folder."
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
        Q4NativeSecondaryButton(
          title: model.importingConfig ? "Importing…" : "Import Config",
          size: .small
        ) {
          model.importDetectedConfig()
        }
        .disabled(model.importingConfig || model.fetching || model.playing != nil)
        .fixedSize()
      }
      Text(countText)
        .kitText(12, line: 16)
        .foregroundStyle(theme.fg3)
        .fixedSize(horizontal: false, vertical: true)
      Q4NativePathLine(path: path)
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 8)
  }

  private var launchOptionsSection: some View {
    let fpsBinding = Binding<Q4NativeFrameCap>(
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
    let segmentWidth = floor((Q4NativeMetrics.columnWidth - 28 - 10) / CGFloat(Q4NativeFrameCap.allCases.count))

    return VStack(alignment: .leading, spacing: 6) {
      Q4NativeSectionHeader(title: "LAUNCH OPTIONS")
      Panel {
        VStack(alignment: .leading, spacing: 6) {
          Text("Frame cap")
            .kitDisplay(16, tracking: 0.6)
            .foregroundStyle(theme.fg)
            .lineLimit(1)
          Segmented(
            name: "Frame cap",
            options: Q4NativeFrameCap.allCases.map { Segmented<Q4NativeFrameCap>.Option(label: $0.label, value: $0) },
            selection: fpsBinding,
            segmentWidth: segmentWidth
          )
          .disabled(controlsDisabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)

        Q4NativeSettingRow(
          title: "Metal Performance HUD",
          hint: "Toggle in-game with Shift+F10."
        ) {
          Toggle("Metal Performance HUD", isOn: hudBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        Q4NativeSettingRow(
          title: "Skip launcher on startup",
          hint: "Hold Option when opening to show this window."
        ) {
          Toggle("Skip launcher on startup", isOn: skipBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        Q4NativeSettingRow(
          title: "Debug logging",
          hint: "Saves detailed frame stats for bug reports; slight FPS cost."
        ) {
          Toggle("Debug logging", isOn: debugBinding)
            .toggleStyle(KitToggleStyle())
            .labelsHidden()
            .disabled(controlsDisabled)
        }

        Q4NativeSettingRow(
          title: "Diagnostic logs",
          hint: "Saves a redacted zip for bug reports."
        ) {
          Q4NativeSecondaryButton(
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

  private var sourceInfoSection: some View {
    VStack(alignment: .leading, spacing: 6) {
      Q4NativeSectionHeader(title: "SOURCE & ENGINE")
      Panel {
        VStack(alignment: .leading, spacing: 4) {
          HStack(alignment: .center, spacing: 8) {
            Text("openQ4 + Metal 3 (\(model.openQ4Commit))")
              .kitDisplay(15, tracking: 0.5)
              .foregroundStyle(theme.fg)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            if model.bundledSourceDir != nil {
              Q4NativeSecondaryButton(title: "Open Source", size: .small) {
                model.openBundledSourceFolder()
              }
              .fixedSize()
            }
          }
          Text(model.resolvedBasePath != nil ? "Active fs_basepath and bundled GPLv3 source." : "Select retail q4base files above to set fs_basepath.")
            .kitText(12, line: 16)
            .foregroundStyle(theme.fg3)
            .fixedSize(horizontal: false, vertical: true)
          if let basePath = model.resolvedBasePath {
            Q4NativePathLine(path: basePath)
          }
          if let srcDir = model.bundledSourceDir {
            Q4NativePathLine(path: srcDir)
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
      }
    }
  }

  @ViewBuilder
  private var actionArea: some View {
    VStack(alignment: .leading, spacing: 10) {
      if isBusy {
        Q4NativeBusyStatus(label: "Copying Game Files…")
        if let progress = model.importProgress {
          ProgressAmount(done: progress.done, total: progress.total)
        }
      } else if primaryIsGetSteam {
        HintLine(text: "Steam was not found in Applications.")
        PrimaryButton(title: "Get Steam", icon: .external) {
          model.openGetSteam()
        }
        .keyboardShortcut(.defaultAction)

        Q4NativeSecondaryButton(title: "Open Download Guide", size: .large, fullWidth: true) {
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

struct Q4NativeDepotGuideView: View {
  @ObservedObject var model: Q4NativeOnboardingModel
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var smoothAnimation: Animation? {
    reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)
  }

  private var copyStepTitle: String {
    if model.using { return "Copying game files…" }
    if model.autoCloned { return "Game files ready" }
    return "Copy files into Quake 4 Native"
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
        Text("Click Steam's console, press ⌘V and Enter for both depots. This window stays on top and prepares q4base automatically.")
          .kitText(12, line: 17)
          .foregroundStyle(theme.fg3)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack(alignment: .top, spacing: Q4NativeMetrics.columnSpacing) {
        VStack(alignment: .leading, spacing: 12) {
          Panel {
            VStack(alignment: .leading, spacing: 10) {
              HStack(alignment: .center, spacing: 10) {
                Q4NativeStepMarker(state: .done)
                Text("Press ⌘V and Enter in Steam's console")
                  .kitDisplay(16, tracking: 0.6)
                  .foregroundStyle(theme.fg)
                  .lineLimit(1)
                  .minimumScaleFactor(0.85)
              }

              commandRow(
                command: Q4NativeArt.depotCoreCommand,
                copied: model.copiedTarget == .core,
                accessibilityName: "Copy core depot download command"
              ) {
                model.copyCommand(.core)
              }

              commandRow(
                command: Q4NativeArt.depotLangCommand,
                copied: model.copiedTarget == .lang,
                accessibilityName: "Copy language depot download command"
              ) {
                model.copyCommand(.lang)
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
            .animation(smoothAnimation, value: model.copiedTarget)
          }

          if let problem = model.problem {
            ProblemLine(message: problem)
          }

          if model.using {
            Q4NativeBusyStatus(label: "Copying Game Files…")
          } else {
            Q4NativeSecondaryButton(title: "Back", size: .large, fullWidth: true) {
              model.cancelDepotGuide()
            }
          }
        }
        .frame(width: Q4NativeMetrics.columnWidth, alignment: .leading)

        Panel {
          VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
              Q4NativeStepMarker(state: downloadingStepState)
              Text(snap.allReady ? "All files downloaded" : "Waiting for Steam download")
                .kitDisplay(16, tracking: 0.6)
                .foregroundStyle(theme.fg)
                .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 8) {
              Q4NativeDepotProgressRow(
                name: "q4base/pak001–pak022.pk4",
                fraction: snap.coreFraction,
                ready: snap.coreReady,
                statusText: snap.coreReady
                  ? "\(Q4NativeArt.requiredCorePakCount)/\(Q4NativeArt.requiredCorePakCount) (\(megabytes(snap.coreBytes)) MB)"
                  : (snap.corePaksFound > 0
                    ? "\(snap.corePaksValid)/\(Q4NativeArt.requiredCorePakCount) paks"
                    : "Waiting for Steam…")
              )

              Q4NativeDepotProgressRow(
                name: snap.langPakName.map { "q4base/\($0)" } ?? "q4base/zpak_english.pk4",
                fraction: snap.langReady ? 1 : (snap.langBytes > 0 ? 0.5 : 0),
                ready: snap.langReady,
                statusText: snap.langReady
                  ? "\(megabytes(snap.langBytes)) MB"
                  : (snap.langBytes > 0 ? "Verifying…" : "Waiting for Steam…")
              )

              if snap.coreReady && !snap.allReady && snap.coreOnlyStableSeconds >= 10 {
                HStack(alignment: .center, spacing: 8) {
                  Text("Core paks are ready, but the base language archive has not appeared yet.")
                    .kitText(11, line: 15)
                    .foregroundStyle(theme.fg3)
                    .fixedSize(horizontal: false, vertical: true)
                  Spacer(minLength: 0)
                  Q4NativeSecondaryButton(title: "Import Anyway", size: .small) {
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
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snap.corePaksValid)
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: snap.langReady)

          VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
              Q4NativeStepMarker(state: copyStepState)
              Text(copyStepTitle)
                .kitDisplay(16, tracking: 0.6)
                .foregroundStyle(copyStepState == .pending ? theme.fg2 : theme.fg)
                .lineLimit(1)
            }
            if model.using, let progress = model.importProgress {
              ProgressAmount(done: progress.done, total: progress.total)
                .padding(.leading, 28)
            } else if model.using {
              Text("Preparing retail q4base files…")
                .kitText(12)
                .foregroundStyle(theme.fg3)
                .lineLimit(1)
                .padding(.leading, 28)
            } else if !model.autoCloned {
              Text("Runs automatically once both depots finish.")
                .kitText(12)
                .foregroundStyle(theme.fg3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 28)
            }
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 11)
        }
        .frame(width: Q4NativeMetrics.columnWidth, alignment: .leading)
      }
    }
  }

  private func commandRow(
    command: String,
    copied: Bool,
    accessibilityName: String,
    action: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 8) {
      Text(command)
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
            .strokeBorder(copied ? theme.good.opacity(0.75) : theme.border, lineWidth: 1)
        )

      Q4NativeSecondaryButton(
        title: copied ? "Copied" : "Copy",
        icon: copied ? "checkmark.circle.fill" : "doc.on.doc",
        iconColor: copied ? theme.good : theme.fg2,
        textColor: copied ? theme.good : theme.fg,
        size: .small,
        accessibilityName: accessibilityName,
        action: action
      )
      .fixedSize()
    }
  }
}

private struct Q4NativeDepotProgressRow: View {
  let name: String
  let fraction: Double
  let ready: Bool
  let statusText: String
  @Environment(\.theme) private var theme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            Text(statusText)
              .kitText(11, .medium)
              .foregroundStyle(theme.good)
              .monospacedDigit()
          }
          .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
        } else {
          Text(statusText)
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
              .fill(ready ? theme.good : theme.accentText)
              .frame(width: box.size.width * fraction)
              .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
          }
        }
        .clipShape(Capsule())
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityValue(ready ? "Complete, \(statusText)" : statusText)
  }
}

private struct Q4NativeFooter: View {
  @Environment(\.theme) private var theme

  var body: some View {
    Text(Q4NativeArt.unofficial)
      .kitText(11, line: 15)
      .foregroundStyle(theme.fg3)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}
