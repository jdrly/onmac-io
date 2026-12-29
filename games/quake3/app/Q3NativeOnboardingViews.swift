import AppKit
import SwiftUI

enum Q3NativeSetupStep: Equatable, Sendable {
  case welcome
  case chooseSource
  case steamAction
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

private struct Q3NativeStageModSelector: View {
  let mods: [Q3NativeMod]
  let selectedID: String
  let selectedName: String
  let enabled: Bool
  let onSelect: @MainActor (String) -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false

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
      HStack(spacing: 8) {
        Image(systemName: "gamecontroller")
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(palette.accent)
          .accessibilityHidden(true)
        Text(selectedName)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(palette.textPrimary)
          .lineLimit(1)
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(palette.textMuted)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 14)
      .frame(height: LauncherShellMetrics.patchNotesButtonHeight)
      .background(
        Capsule().fill(
          Color(.sRGB, red: 1, green: 1, blue: 1, opacity: hovered && enabled ? 0.12 : 0.075)
        )
      )
      .overlay(
        Capsule().strokeBorder(
          Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.36 : hovered && enabled ? 0.28 : 0.16),
          lineWidth: 1
        )
      )
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .opacity(enabled ? 1 : 0.45)
    .onHover { hovered = $0 }
    .accessibilityLabel("Game or Mod")
    .accessibilityValue(selectedName)
  }
}

@MainActor
struct Q3NativeOnboardingWindow: View {
  @ObservedObject var model: Q3NativeOnboardingModel
  @ObservedObject private var updateState = Q3NativeUpdates.state
  @StateObject private var navigation: LauncherNavigationState
  @State private var setupStep: Q3NativeSetupStep
  @State private var changingSource: Bool
  @State private var transientNotice: LauncherNotice?
  @State private var noticeTask: Task<Void, Never>?

  private let previewOfferVersion: String?
  private let previewReleases: LauncherReleasesModel?
  private let previewNotice: LauncherNotice?

  init(
    model: Q3NativeOnboardingModel,
    navigation: LauncherNavigationState? = nil,
    setupStep: Q3NativeSetupStep = .welcome,
    changingSource: Bool = false,
    offerVersion: String? = nil,
    releases: LauncherReleasesModel? = nil,
    notice: LauncherNotice? = nil
  ) {
    self.model = model
    _navigation = StateObject(wrappedValue: navigation ?? LauncherNavigationState())
    _setupStep = State(initialValue: setupStep)
    _changingSource = State(initialValue: changingSource)
    self.previewOfferVersion = offerVersion
    self.previewReleases = releases
    self.previewNotice = notice
  }

  private var profile: LauncherProfile { LauncherProfile.q3 }

  private var isBusy: Bool {
    model.fetching || model.playing != nil
  }

  private var offeredVersion: String? {
    previewOfferVersion ?? Q3NativeUpdates.availableVersion
  }

  private var showUpdateOffer: Bool {
    guard model.hasScript, model.loaded, model.phase == .choices, !isBusy else { return false }
    if previewOfferVersion != nil {
      return !updateState.offerDismissed
    }
    return Q3NativeUpdates.hasPendingOffer
  }

  private var activeSourceBadge: String? {
    guard let source = model.readyOn else { return nil }
    switch source {
    case .depot, .steam: return "Steam"
    case .folder: return "Folder"
    }
  }

  private var activeSourceTitle: String {
    guard let source = model.readyOn else { return "Not installed" }
    switch source {
    case .depot: return "Steam for Mac"
    case .steam: return model.steamInstallSourceLabel
    case .folder: return model.inUseLabel ?? "Existing Quake III Arena folder"
    }
  }

  private var activeConfigLabel: String {
    if model.importedConfigFrom != nil {
      return "Imported config"
    }
    if model.proDefaultsApplied {
      return "Starter Config"
    }
    return "Default config"
  }

  private var fpsChipText: String {
    model.frameCap == .uncapped ? "Uncapped" : "\(model.frameCap.rawValue) FPS"
  }

  private var activeNotice: LauncherNotice? {
    if let previewNotice { return previewNotice }
    if model.isDepotGuide && model.copiedFeedback {
      return LauncherNotice(
        id: "command-copied",
        message: "Command copied",
        symbolName: "checkmark.circle",
        tone: .accent
      )
    }
    return transientNotice
  }

  var body: some View {
    let (stage, actions) = buildStageAndActions()
    let releases = previewReleases ?? LauncherReleasesModel.github(
      profile: profile,
      offeredVersion: Q3NativeUpdates.availableVersion
    )
    let snapshot = LauncherSnapshot(
      stage: stage,
      actions: actions,
      settings: buildSettings(),
      legal: Q3NativeBundleMetadata.legalModel,
      releases: releases,
      modal: nil,
      notice: activeNotice,
      onOpenURL: { url in
        _ = model.openURL(url)
      }
    )

    LauncherShellView(
      profile: profile,
      snapshot: snapshot,
      navigation: navigation
    )
    .background(
      Q3NativeWindowLevel(floating: model.isDepotGuide)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    )
    .onChange(of: model.autoCloned) { _, cloned in
      if cloned {
        changingSource = false
      }
    }
    .onChange(of: model.readyOn) { previous, current in
      if previous != current && current != nil {
        changingSource = false
      }
    }
    .onDisappear {
      noticeTask?.cancel()
      noticeTask = nil
    }
  }

  private func showSavedNotice(_ message: String = "Settings saved") {
    noticeTask?.cancel()
    transientNotice = LauncherNotice(
      id: "notice-\(message)",
      message: message,
      symbolName: "checkmark.circle",
      tone: .accent
    )
    noticeTask = Task {
      try? await Task.sleep(nanoseconds: 2_200_000_000)
      guard !Task.isCancelled else { return }
      transientNotice = nil
    }
  }

  private func changeSource() {
    _ = navigation.closeDrawer()
    if model.isDepotGuide { model.cancelDepotGuide() }
    if showUpdateOffer { Q3NativeUpdates.dismissOffer() }
    changingSource = true
    setupStep = .chooseSource
  }

  private func buildStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    if !model.hasScript {
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup unavailable", tone: .danger),
        header: .logo,
        bodyText: model.problem ?? "This copy of \(Q3NativeArt.name) is missing its setup configuration and cannot import files.",
        bodyTone: .danger
      )
      let actions = LauncherActionBar(
        primary: .button("Play", icon: LauncherActionIcon("play", placement: .leading), enabled: false) {}
      )
      return (stage, actions)
    }

    if !model.loaded {
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .spinner, label: "Checking files", tone: .accent),
        header: .logo,
        bodyText: "Checking your Quake III Arena files on this Mac."
      )
      let actions = LauncherActionBar(primary: .busy("Checking..."))
      return (stage, actions)
    }

    if case let .depotGuide(kind) = model.phase {
      return depotGuideStageAndActions(kind: kind)
    }

    if isBusy {
      return busyStageAndActions()
    }

    if showUpdateOffer {
      return updateOfferStageAndActions()
    }

    if model.readyOn != nil && !changingSource {
      return readyStageAndActions()
    }

    return setupStageAndActions()
  }

  private func updateOfferStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let version = offeredVersion
    let body: String
    if let version {
      body = "Quake III Arena \(version) updates the launcher and game engine. Quake III Arena will restart to finish the update."
    } else {
      body = "A newer version of Quake III Arena is available. Quake III Arena will restart to finish the update."
    }
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: "Launcher update", tone: .accent, badge: version),
      header: .heading("Update available"),
      bodyText: body,
      inlinePill: LauncherInlinePill(title: "Patch notes", symbolName: "doc.text", kind: .patchNotes, action: nil)
    )
    let canInstall = (Q3NativeUpdates.hasFeed || previewOfferVersion != nil) && !updateState.checking
    let actions = LauncherActionBar(
      primary: .button(
        "Update now",
        icon: LauncherActionIcon("arrow.right", placement: .trailing),
        enabled: canInstall
      ) {
        if navigation.activeDrawer != nil {
          _ = navigation.closeDrawer()
        }
        Q3NativeUpdates.checkNow()
      },
      secondary: LauncherSecondaryAction(title: "Later") {
        if navigation.activeDrawer == .patchNotes {
          _ = navigation.closeDrawer()
        }
        Q3NativeUpdates.dismissOffer()
      }
    )
    return (stage, actions)
  }

  private func readyStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let headline = model.missionpackReady ? "Quake III Arena and Team Arena" : "Full game and mods"
    let chips: [LauncherSummaryChip] = [
      LauncherSummaryChip(id: "fps", symbolName: "display", text: fpsChipText),
      LauncherSummaryChip(id: "cfg", symbolName: "slider.horizontal.3", text: activeConfigLabel),
    ]
    let inlinePill: LauncherInlinePill?
    if model.taAvailableToImport && !model.isInstallingMod {
      inlinePill = LauncherInlinePill(
        title: "Import Team Arena",
        symbolName: "plus.circle",
        kind: .action,
        enabled: !model.isConfigBusy
      ) {
        model.importTeamArena()
      }
    } else {
      inlinePill = nil
    }
    let customContent: AnyView?
    if model.showModPicker {
      customContent = AnyView(
        Q3NativeStageModSelector(
          mods: model.mods,
          selectedID: model.selectedMod,
          selectedName: model.selectedModDisplayName,
          enabled: model.loaded && !isBusy && !model.isInstallingMod
        ) { modID in
          model.setSelectedMod(modID)
        }
      )
    } else {
      customContent = nil
    }
    let bodyText = model.problem ?? (model.isInstallingMod ? model.installingModLabel : nil)
    let bodyTone: LauncherTone = model.problem != nil ? .danger : .accent
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dot, label: "Ready to play", tone: .accent, badge: activeSourceBadge),
      header: .logo,
      headline: headline,
      bodyText: bodyText,
      bodyTone: bodyTone,
      summaryChips: chips,
      inlinePill: inlinePill,
      customContent: customContent
    )
    let secondary: LauncherSecondaryAction?
    if (model.readyOn == .depot || model.readyOn == .steam) && model.steamApp != .absent {
      secondary = LauncherSecondaryAction(title: "Show Steam") {
        model.showSteamApp()
      }
    } else {
      secondary = nil
    }
    let primary: LauncherPrimaryAction
    if model.isInstallingMod {
      primary = .busy(model.installingModLabel)
    } else {
      let canPlay = (model.readyOn != nil || model.canPlaySelected) && !model.isConfigBusy
      primary = .button("Play", icon: LauncherActionIcon("play", placement: .leading), enabled: canPlay) {
        if let active = model.readyOn, model.choice != active {
          model.selectSourceOnly(active)
        }
        model.play()
      }
    }
    return (stage, LauncherActionBar(primary: primary, secondary: secondary))
  }

  private func setupStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    switch setupStep {
    case .welcome:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Quake III Arena on Mac", tone: .accent),
        header: .logo,
        bodyText: model.problem ?? "Play Quake III Arena natively on Apple silicon. Use your Steam copy or an existing game folder.",
        bodyTone: model.problem != nil ? .danger : .muted,
        footnoteText: "Independent fan project by \(profile.footerDomain)"
      )
      let actions = LauncherActionBar(
        primary: .button("Get started", icon: LauncherActionIcon("arrow.right", placement: .trailing)) {
          if model.steamInstallFound {
            model.selectSourceOnly(.steam)
          }
          setupStep = .chooseSource
        }
      )
      return (stage, actions)

    case .chooseSource:
      return chooseSourceStageAndActions()

    case .steamAction:
      return steamActionStageAndActions()
    }
  }

  private func chooseSourceStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let steamSelected = model.choice == .depot || model.choice == .steam
    let cards: [LauncherSourceCard] = [
      LauncherSourceCard(
        id: "steam",
        title: "Steam",
        symbolName: "arrow.down.to.line",
        selected: steamSelected
      ) {
        model.selectSourceOnly(model.steamInstallFound ? .steam : .depot)
      },
      LauncherSourceCard(
        id: "folder",
        title: "Folder",
        symbolName: "folder",
        selected: model.choice == .folder
      ) {
        model.selectSourceOnly(.folder)
      },
    ]

    let backAction = LauncherSecondaryAction(title: "Back") {
      if changingSource, model.readyOn != nil {
        model.cancelSourceChange()
        changingSource = false
      } else {
        setupStep = .welcome
      }
    }

    if steamSelected {
      if model.steamInstallFound {
        let stage = LauncherStageState(
          status: LauncherStageStatus(indicator: .dash, label: "Game files", tone: .accent, badge: model.steamInstallSourceLabel),
          header: .heading("Quake III Arena found"),
          bodyText: model.problem ?? "An existing Steam installation was found in \(model.steamInstallSourceLabel). Copy the full game without changing the original files.",
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: model.steamInstallDisplayPath.map {
            LauncherInlinePill(title: q3ShortPath($0), symbolName: "folder", kind: .verified, action: nil)
          }
        )
        let actions = LauncherActionBar(
          primary: .button(
            model.readyOn == .steam ? "Play" : "Import & Play",
            icon: LauncherActionIcon(model.readyOn == .steam ? "play" : "arrow.down.to.line", placement: .leading)
          ) {
            model.selectSourceOnly(.steam)
            model.play()
          },
          secondary: backAction
        )
        return (stage, actions)
      }

      if model.depotFound {
        let stage = LauncherStageState(
          status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 1 of 3"),
          header: .heading("Choose game files"),
          bodyText: model.problem ?? "Full game found in your Steam library. Quake III Arena will copy the game files into its own folder.",
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: model.depotDisplayPath.map {
            LauncherInlinePill(title: q3ShortPath($0), symbolName: "checkmark.circle", kind: .verified, action: nil)
          }
        )
        let actions = LauncherActionBar(
          primary: .button(
            model.playsAtOnce ? "Play" : "Import & Play",
            icon: LauncherActionIcon(model.playsAtOnce ? "play" : "arrow.right", placement: model.playsAtOnce ? .leading : .trailing)
          ) {
            model.selectSourceOnly(.depot)
            model.play()
          },
          secondary: backAction
        )
        return (stage, actions)
      }

      let depotErr = model.status["depot_message"] ?? ""
      let bodyText: String
      let bodyTone: LauncherTone
      if let problem = model.problem {
        bodyText = problem
        bodyTone = .danger
      } else if !depotErr.isEmpty && model.depotState != "downloading" {
        bodyText = depotErr
        bodyTone = .danger
      } else {
        bodyText = "Download Quake III Arena with Steam for Mac. Sign in with an account that owns the game."
        bodyTone = .muted
      }
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 1 of 3"),
        header: .heading("Choose game files"),
        bodyText: bodyText,
        bodyTone: bodyTone,
        sourceCards: cards
      )
      let actions = LauncherActionBar(
        primary: .button("Continue", icon: LauncherActionIcon("arrow.right", placement: .trailing)) {
          if model.steamApp == .running {
            model.startSteamDepotGuide(for: .baseq3)
          } else {
            setupStep = .steamAction
          }
        },
        secondary: backAction
      )
      return (stage, actions)
    }

    switch model.folderState {
    case "ok":
      let foundCopy = model.folderHasTeamArena
        ? "Quake III Arena and Team Arena found. The launcher will copy the files into its own folder."
        : "Quake III Arena found. The launcher will copy the game files into its own folder."
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 1 of 3"),
        header: .heading("Choose game files"),
        bodyText: model.problem ?? foundCopy,
        bodyTone: model.problem != nil ? .danger : .muted,
        sourceCards: cards,
        inlinePill: LauncherInlinePill(
          title: q3ShortPath(model.folderDisplayPath ?? "pak0.pk3"),
          symbolName: "checkmark.circle",
          kind: .verified,
          action: { model.chooseFolder() }
        )
      )
      let actions = LauncherActionBar(
        primary: .button(
          model.playsAtOnce ? "Play" : "Import & Play",
          icon: LauncherActionIcon(model.playsAtOnce ? "play" : "arrow.right", placement: model.playsAtOnce ? .leading : .trailing)
        ) {
          model.play()
        },
        secondary: backAction
      )
      return (stage, actions)

    case "missing":
      let errText = model.problem ?? (model.folderMessage.isEmpty
        ? "No baseq3/pak0.pk3..pak8.pk3 in this folder. Choose your Quake III Arena folder or select pak0.pk3."
        : model.folderMessage)
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 1 of 3"),
        header: .heading("Choose game files"),
        bodyText: errText,
        bodyTone: .danger,
        sourceCards: cards,
        inlinePill: LauncherInlinePill(title: "Choose again...", symbolName: "folder", kind: .action) {
          model.chooseFolder()
        }
      )
      let actions = LauncherActionBar(
        primary: .button("Continue", icon: LauncherActionIcon("arrow.right", placement: .trailing), enabled: false) {},
        secondary: backAction
      )
      return (stage, actions)

    default:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 1 of 3"),
        header: .heading("Choose game files"),
        bodyText: model.problem ?? "Choose a Quake III Arena folder or pak0.pk3. The launcher copies the files and leaves your originals in place.",
        bodyTone: model.problem != nil ? .danger : .muted,
        sourceCards: cards,
        inlinePill: LauncherInlinePill(title: "Choose a folder or file...", symbolName: "folder", kind: .action) {
          model.chooseFolder()
        }
      )
      let actions = LauncherActionBar(
        primary: .button("Continue", icon: LauncherActionIcon("arrow.right", placement: .trailing), enabled: false) {},
        secondary: backAction
      )
      return (stage, actions)
    }
  }

  private func steamActionStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let backAction = LauncherSecondaryAction(title: "Back") {
      setupStep = .chooseSource
    }

    switch model.steamApp {
    case .absent:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 2 of 3"),
        header: .heading("Get Steam"),
        bodyText: model.problem ?? "Install Steam for Mac and sign in with the account that owns Quake III Arena. Return here to open the download guide.",
        bodyTone: model.problem != nil ? .danger : .muted,
        inlinePill: LauncherInlinePill(title: "Open download guide", symbolName: "book", kind: .action) {
          model.startSteamDepotGuide(for: .baseq3)
        }
      )
      let actions = LauncherActionBar(
        primary: .button("Get Steam", icon: LauncherActionIcon("arrow.up.right.square", placement: .leading)) {
          model.openGetSteam()
        },
        secondary: backAction
      )
      return (stage, actions)

    case .stopped:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 2 of 3"),
        header: .heading("Open Steam"),
        bodyText: model.problem ?? "Start Steam and sign in. The launcher will open the console so you can download the original Quake III Arena files.",
        bodyTone: model.problem != nil ? .danger : .muted,
        inlinePill: LauncherInlinePill(title: "Open download guide", symbolName: "book", kind: .action) {
          model.startSteamDepotGuide(for: .baseq3)
        }
      )
      let primary: LauncherPrimaryAction = model.openingSteam
        ? .busy("Starting Steam...")
        : .button("Open Steam", icon: LauncherActionIcon("arrow.right", placement: .trailing)) {
          model.triggerOpenSteam()
        }
      return (stage, LauncherActionBar(primary: primary, secondary: backAction))

    case .running:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Steam ready", tone: .accent, badge: "Step 2 of 3"),
        header: .heading("Steam is running"),
        bodyText: model.problem ?? "Steam is ready. Open the Steam console to download the original Quake III Arena files.",
        bodyTone: model.problem != nil ? .danger : .muted
      )
      let actions = LauncherActionBar(
        primary: .button("Download via Steam", icon: LauncherActionIcon("arrow.down.to.line", placement: .leading)) {
          model.startSteamDepotGuide(for: .baseq3)
        },
        secondary: backAction
      )
      return (stage, actions)
    }
  }

  private func depotGuideStageAndActions(kind: Q3NativeDepotKind) -> (LauncherStageState, LauncherActionBar) {
    let isImporting = kind == .missionpack ? model.importingTeamArena : model.using
    if isImporting {
      return busyStageAndActions(forceBadge: kind == .missionpack ? "Team Arena" : "Steam")
    }

    let snap = kind == .missionpack ? model.taDepotSnapshot : model.depotSnapshot
    let heading: String
    if snap.allReady {
      heading = "Files verified"
    } else if snap.presentPaks > 0 || snap.hasTempFiles {
      heading = "Waiting for Steam"
    } else {
      heading = "Run the command"
    }

    let bodyText: String
    let bodyTone: LauncherTone
    if let problem = model.problem {
      bodyText = problem
      bodyTone = .danger
    } else if snap.allReady {
      bodyText = kind == .missionpack
        ? "Team Arena files are verified and ready to import."
        : "All 9 game files are verified. Quake III Arena is ready to import them."
      bodyTone = .muted
    } else if snap.presentPaks > 0 || snap.hasTempFiles {
      bodyText = kind == .missionpack
        ? "Leave Steam open. Team Arena will import once the download finishes."
        : "Leave Steam open. Quake III Arena will prepare the game once all 9 files finish downloading."
      bodyTone = .muted
    } else {
      bodyText = "Copy this command, click the Steam console, then press \u{2318}V and Return."
      bodyTone = .muted
    }

    var fileRows: [LauncherFileCheckRow] = [
      depotCheckRow(id: kind.subdir, filename: kind.fileSummary, snapshot: snap),
    ]
    if kind == .baseq3 && (model.taDepotSnapshot.depotExists || model.taDepotSnapshot.validPaks > 0) {
      fileRows.append(
        depotCheckRow(
          id: "missionpack",
          filename: Q3NativeDepotKind.missionpack.fileSummary,
          snapshot: model.taDepotSnapshot
        )
      )
    }

    let inlinePill: LauncherInlinePill?
    if model.steamApp == .stopped {
      inlinePill = LauncherInlinePill(
        title: model.openingSteam ? "Starting Steam..." : "Open Steam",
        symbolName: "arrow.up.right.square",
        kind: .action,
        enabled: !model.openingSteam
      ) {
        model.triggerOpenSteam()
      }
    } else if model.steamApp == .absent {
      inlinePill = LauncherInlinePill(title: "Get Steam", symbolName: "arrow.up.right", kind: .action) {
        model.openGetSteam()
      }
    } else {
      inlinePill = nil
    }

    let statusLabel = kind == .missionpack ? "Team Arena download" : "Steam download"
    let statusBadge = kind == .missionpack ? "Team Arena" : "Step 3 of 3"
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: statusLabel, tone: .accent, badge: statusBadge),
      header: .heading(heading),
      bodyText: bodyText,
      bodyTone: bodyTone,
      commandBox: LauncherCommandBox(command: kind.command, copied: model.copiedFeedback) {
        model.copyDepotCommand(for: kind)
      },
      fileChecks: fileRows,
      inlinePill: inlinePill
    )

    let primary: LauncherPrimaryAction
    if model.problem != nil && snap.allReady {
      primary = .button("Retry import", icon: LauncherActionIcon("arrow.clockwise", placement: .leading)) {
        model.retryDepotImport(for: kind)
      }
    } else {
      primary = .button("Open Steam Console", icon: LauncherActionIcon("arrow.up.right.square", placement: .leading)) {
        model.reopenSteamConsole()
      }
    }
    let actions = LauncherActionBar(
      primary: primary,
      secondary: LauncherSecondaryAction(title: "Back") {
        model.cancelDepotGuide()
      }
    )
    return (stage, actions)
  }

  private func depotCheckRow(
    id: String,
    filename: String,
    snapshot: Q3NativeDepotSnapshot
  ) -> LauncherFileCheckRow {
    if snapshot.allReady {
      let detail = snapshot.totalBytes > 0 ? "Verified (\(q3FormatBytes(snapshot.totalBytes)))" : "Verified"
      return LauncherFileCheckRow(id: id, filename: filename, statusText: detail, state: .done)
    }
    if snapshot.hasTempFiles {
      return LauncherFileCheckRow(id: id, filename: filename, statusText: "Downloading", state: .current)
    }
    if snapshot.filesReady {
      return LauncherFileCheckRow(id: id, filename: filename, statusText: "Verifying", state: .current)
    }
    if snapshot.hasInvalidPaks {
      return LauncherFileCheckRow(id: id, filename: filename, statusText: "Downloading", state: .current)
    }
    if snapshot.presentPaks > 0 {
      let label = snapshot.expectedPaks == 1
        ? "Downloading"
        : "\(snapshot.validPaks) of \(snapshot.expectedPaks)"
      return LauncherFileCheckRow(id: id, filename: filename, statusText: label, state: .current)
    }
    return LauncherFileCheckRow(id: id, filename: filename, statusText: "Waiting", state: .pending)
  }

  private func busyStageAndActions(forceBadge: String? = nil) -> (LauncherStageState, LauncherActionBar) {
    let isTeamArena = model.importingTeamArena
    let progress = model.importProgress
    let fraction: Double?
    let percentText: String?
    let detail: String?
    if let progress, progress.total > 0 {
      let clamped = min(max(Double(progress.done) / Double(progress.total), 0), 1)
      fraction = clamped
      percentText = "\(Int((clamped * 100).rounded()))%"
      detail = "\(q3FormatBytes(progress.done)) of \(q3FormatBytes(progress.total))"
    } else {
      fraction = nil
      percentText = nil
      detail = isTeamArena ? "Preparing Team Arena files..." : "Preparing game files..."
    }

    let badge = forceBadge ?? (isTeamArena ? "Team Arena" : (model.playing == .folder || model.choice == .folder ? "Folder" : "Steam"))
    let steps: [LauncherProgressStep] = isTeamArena
      ? [
        LauncherProgressStep(id: "verify", title: "Check missionpack/pak0.pk3", state: .done),
        LauncherProgressStep(id: "copy", title: "Copy Team Arena files", state: .current),
        LauncherProgressStep(id: "refresh", title: "Enable Team Arena in mods", state: .pending),
      ]
      : [
        LauncherProgressStep(id: "verify", title: "Check baseq3/pak0.pk3..pak8.pk3", state: .done),
        LauncherProgressStep(id: "copy", title: "Copy game files", state: .current),
        LauncherProgressStep(id: "save", title: "Save file source", state: .pending),
      ]
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: isTeamArena ? "Team Arena" : "Setup", tone: .accent, badge: badge),
      header: .heading(isTeamArena ? "Importing Team Arena" : "Importing", trailingMetric: percentText),
      progress: LauncherProgressBlock(fraction: fraction, detail: detail, steps: steps)
    )
    return (stage, LauncherActionBar(primary: .busy("Importing...")))
  }

  private func buildSettings() -> LauncherSettingsModel {
    let controlsEnabled = model.loaded && !isBusy
    let configActionsEnabled = model.loaded && !model.isConfigBusy && !isBusy && !model.isInstallingMod

    let graphicsTab = LauncherSettingsTab(
      id: "graphics",
      title: "Graphics",
      symbolName: "display",
      sections: [
        LauncherSettingsSection(
          id: "display",
          title: "Display",
          rows: [
            LauncherSettingsRow(
              id: "fps-cap",
              title: "FPS cap",
              subtitle: "Classic Quake III Arena movement physics depend on frame rate.",
              error: model.prefsProblem,
              kind: .menu(
                options: Q3NativeFrameCap.allCases.map {
                  LauncherMenuOption(id: $0.rawValue, label: $0.label)
                },
                selectionID: model.frameCap.rawValue,
                enabled: controlsEnabled,
                onSelect: { raw in
                  if let cap = Q3NativeFrameCap(rawValue: raw) {
                    model.setFrameCap(cap)
                    showSavedNotice()
                  }
                }
              )
            ),
            LauncherSettingsRow(
              id: "perf-hud",
              title: "Performance HUD",
              kind: .toggle(
                isOn: model.metalHUD,
                enabled: controlsEnabled,
                onChange: { enabled in
                  model.setMetalHUD(enabled)
                  showSavedNotice()
                }
              )
            ),
          ]
        ),
        LauncherSettingsSection(
          id: "launcher",
          title: "Launcher",
          rows: [
            LauncherSettingsRow(
              id: "skip-launcher",
              title: "Skip launcher on startup",
              subtitle: "Hold Option when opening Quake III Arena to show the launcher.",
              kind: .toggle(
                isOn: model.skipLauncher,
                enabled: controlsEnabled,
                onChange: { enabled in
                  model.setSkipLauncher(enabled)
                  showSavedNotice()
                }
              )
            ),
          ]
        ),
      ]
    )

    var configRows: [LauncherSettingsRow] = [
      LauncherSettingsRow(
        id: "active-config",
        title: activeConfigLabel,
        error: model.configProblem,
        kind: .action(
          labels: LauncherActionLabels(idle: "Open Folder"),
          phase: model.homeConfigDir != nil ? .idle : .disabled,
          onTap: { model.openConfigFolder() }
        )
      ),
      LauncherSettingsRow(
        id: "import-config",
        title: "Import config",
        kind: .action(
          labels: LauncherActionLabels(idle: "Import...", busy: "Importing..."),
          phase: model.importingConfig ? .busy : (configActionsEnabled ? .idle : .disabled),
          onTap: { model.chooseConfigFolder() }
        )
      ),
    ]

    if let detectedDir = model.detectedConfigDir, detectedDir != model.importedConfigFrom {
      let detectedTitle: String
      if let label = model.detectedConfigLabel, !label.isEmpty {
        detectedTitle = "\(label) config found"
      } else {
        detectedTitle = "Existing config found"
      }
      configRows.append(
        LauncherSettingsRow(
          id: "detected-config",
          title: detectedTitle,
          kind: .action(
            labels: LauncherActionLabels(idle: "Import Config", busy: "Importing..."),
            phase: model.importingConfig ? .busy : (configActionsEnabled ? .idle : .disabled),
            onTap: { model.importDetectedConfig() }
          )
        )
      )
    }

    let proDefaultsPhase: LauncherRowActionPhase
    if model.applyingDefaults {
      proDefaultsPhase = .busy
    } else if model.configNotice == "Applied" {
      proDefaultsPhase = .applied
    } else if model.canApplyDefaults {
      proDefaultsPhase = .idle
    } else {
      proDefaultsPhase = .disabled
    }

    let syncConfigPhase: LauncherRowActionPhase
    if model.syncingConfig {
      syncConfigPhase = .busy
    } else if model.configNotice == "Synced" {
      syncConfigPhase = .applied
    } else if model.canSyncConfigToMods {
      syncConfigPhase = .idle
    } else {
      syncConfigPhase = .disabled
    }

    let configTab = LauncherSettingsTab(
      id: "config",
      title: "Config",
      symbolName: "doc.text",
      minimumButtonWidth: 115,
      sections: [
        LauncherSettingsSection(id: "config-files", title: "Config files", rows: configRows),
        LauncherSettingsSection(
          id: "presets-and-mods",
          title: "Presets and mods",
          rows: [
            LauncherSettingsRow(
              id: "pro-defaults",
              title: "Starter Config",
              subtitle: "FOV 110, crisp visuals, bright-green enemy models for mods and standard online netcode settings.",
              kind: .action(
                labels: LauncherActionLabels(idle: "Apply", busy: "Applying...", applied: "Applied"),
                phase: proDefaultsPhase,
                onTap: { model.applyProDefaults() }
              )
            ),
            LauncherSettingsRow(
              id: "sync-config",
              title: "Sync to Mods",
              subtitle: "Copy your binds and settings to installed mods.",
              kind: .action(
                labels: LauncherActionLabels(idle: "Sync", busy: "Syncing...", applied: "Synced"),
                phase: syncConfigPhase,
                onTap: { model.syncConfigToMods() }
              )
            ),
          ]
        ),
      ]
    )

    let teamArenaRow: LauncherSettingsRow
    if model.missionpackReady {
      teamArenaRow = LauncherSettingsRow(
        id: "team-arena",
        title: "Team Arena",
        kind: .value(text: "Installed", symbolName: "checkmark.circle", tone: .good)
      )
    } else if model.taAvailableToImport {
      teamArenaRow = LauncherSettingsRow(
        id: "team-arena",
        title: "Team Arena",
        subtitle: "Expansion files found. Ready to import.",
        kind: .action(
          labels: LauncherActionLabels(idle: "Import", busy: "Importing..."),
          phase: model.importingTeamArena ? .busy : (configActionsEnabled ? .idle : .disabled),
          onTap: { model.importTeamArena() }
        )
      )
    } else {
      teamArenaRow = LauncherSettingsRow(
        id: "team-arena",
        title: "Team Arena",
        kind: .action(
          labels: LauncherActionLabels(idle: model.taDepotState == "downloading" ? "Continue download" : "Add via Steam"),
          phase: model.readyOn != nil && !isBusy && !model.isInstallingMod ? .idle : .disabled,
          onTap: {
            _ = navigation.closeDrawer()
            model.startSteamDepotGuide(for: .missionpack)
          }
        )
      )
    }

    var modRows: [LauncherSettingsRow] = []
    if model.showModPicker {
      modRows.append(
        LauncherSettingsRow(
          id: "selected-mod",
          title: "Game / Mod",
          kind: .menu(
            options: model.mods.map { LauncherMenuOption(id: $0.id, label: $0.name) },
            selectionID: model.selectedMod,
            enabled: controlsEnabled && !model.isInstallingMod,
            onSelect: { modID in
              model.setSelectedMod(modID)
              showSavedNotice()
            }
          )
        )
      )
    }

    let selectedCatalog = model.selectedCatalogMod
    modRows.append(
      LauncherSettingsRow(
        id: "mod-catalog",
        title: "Install mod",
        kind: .menu(
          options: model.modCatalog.map { LauncherMenuOption(id: $0.id, label: $0.menuTitle) },
          selectionID: model.selectedCatalogModID,
          enabled: controlsEnabled && !model.isInstallingMod,
          onSelect: { modID in
            model.selectCatalogMod(modID)
          }
        )
      )
    )
    modRows.append(
      LauncherSettingsRow(
        id: "mod-download",
        title: selectedCatalog.name,
        subtitle: model.isInstallingMod
          ? model.installingModLabel
          : (selectedCatalog.installed
            ? "Installed in your Mods folder."
            : "Download \(selectedCatalog.sizeLabel) into your Mods folder."),
        error: model.modsProblem,
        kind: .action(
          labels: LauncherActionLabels(
            idle: selectedCatalog.installed ? "Reinstall" : "Download",
            busy: "Downloading..."
          ),
          phase: model.isInstallingMod
            ? .busy
            : (model.canInstallSelectedCatalogMod ? .idle : .disabled),
          onTap: { model.installSelectedCatalogMod() }
        )
      )
    )
    modRows.append(
      LauncherSettingsRow(
        id: "mods-folder",
        title: "Mods folder",
        kind: .action(
          labels: LauncherActionLabels(idle: "Open Folder"),
          phase: model.modsDir != nil ? .idle : .disabled,
          onTap: { model.openModsFolder() }
        )
      )
    )

    let gameTab = LauncherSettingsTab(
      id: "game",
      title: "Game",
      symbolName: "gamecontroller",
      minimumButtonWidth: 105,
      sections: [
        LauncherSettingsSection(
          id: "game-files",
          title: "Game files",
          rows: [
            LauncherSettingsRow(
              id: "source-name",
              title: activeSourceTitle,
              kind: .value(
                symbolName: model.readyOn != nil ? "checkmark.circle" : "circle.dashed",
                tone: model.readyOn != nil ? .accent : .muted
              )
            ),
            LauncherSettingsRow(
              id: "game-data",
              title: "Quake III Arena data",
              kind: .action(
                labels: LauncherActionLabels(idle: "Open Folder"),
                phase: model.gameDataDir != nil ? .idle : .disabled,
                onTap: { model.openGameDataFolder() }
              )
            ),
            LauncherSettingsRow(
              id: "game-source",
              title: "Game source",
              kind: .action(
                labels: LauncherActionLabels(idle: "Change..."),
                phase: isBusy || model.isInstallingMod || !model.loaded ? .disabled : .idle,
                onTap: changeSource
              )
            ),
            teamArenaRow,
          ]
        ),
        LauncherSettingsSection(id: "mods", title: "Mods", rows: modRows),
        LauncherSettingsSection(
          id: "engine",
          title: "Engine",
          rows: [
            LauncherSettingsRow(
              id: "engine-version",
              title: Q3NativeBundleMetadata.engineVersion,
              kind: .value(symbolName: "cpu", tone: .accent)
            ),
          ]
        ),
      ]
    )

    let versionTitle = Q3NativeBundleMetadata.installedAppVersion.map { "Quake III Arena \($0)" } ?? "Quake III Arena"
    var updateRows: [LauncherSettingsRow] = [
      LauncherSettingsRow(
        id: "current-version",
        title: versionTitle,
        kind: .action(
          labels: LauncherActionLabels(idle: "Check now", busy: "Checking...", disabled: "Unavailable"),
          phase: Q3NativeUpdates.hasFeed ? (updateState.checking ? .busy : .idle) : .disabled,
          onTap: {
            _ = navigation.closeDrawer()
            Q3NativeUpdates.checkNow()
          }
        )
      ),
    ]
    if let available = offeredVersion {
      updateRows.append(
        LauncherSettingsRow(
          id: "available-update",
          title: "Quake III Arena \(available) available",
          kind: .action(
            labels: LauncherActionLabels(idle: "Patch notes"),
            phase: .idle,
            onTap: {
              navigation.openDrawer(.patchNotes, from: .topSettings)
            }
          )
        )
      )
    }

    let updatesTab = LauncherSettingsTab(
      id: "updates",
      title: "Updates",
      symbolName: "arrow.down.circle",
      minimumButtonWidth: 99,
      sections: [
        LauncherSettingsSection(
          id: "launcher-engine",
          title: "Launcher and engine",
          rows: updateRows
        ),
      ]
    )

    let recoveryTab = LauncherSettingsTab(
      id: "recovery",
      title: "Recovery",
      symbolName: "wrench",
      minimumButtonWidth: 115,
      sections: [
        LauncherSettingsSection(
          id: "diagnostics",
          title: "Diagnostics",
          rows: [
            LauncherSettingsRow(
              id: "debug-logging",
              title: "Debug logging",
              subtitle: "Saves detailed frame stats for bug reports; slight FPS cost.",
              error: model.prefsProblem,
              kind: .toggle(
                isOn: model.debugLogging,
                enabled: controlsEnabled,
                onChange: { enabled in
                  model.setDebugLogging(enabled)
                  showSavedNotice()
                }
              )
            ),
            LauncherSettingsRow(
              id: "collect-logs",
              title: "Diagnostic logs",
              kind: .action(
                labels: LauncherActionLabels(idle: "Collect logs...", busy: "Collecting..."),
                phase: model.collectingLogs ? .busy : .idle,
                onTap: { model.collectLogs() }
              )
            ),
          ]
        ),
      ]
    )

    return LauncherSettingsModel(
      sourceBadge: activeSourceBadge,
      tabs: [graphicsTab, configTab, gameTab, updatesTab, recoveryTab]
    )
  }
}

private func q3FormatBytes(_ bytes: Int64) -> String {
  if bytes < 1_048_576 {
    let kb = max(1, (bytes + 512) / 1024)
    return "\(kb) KB"
  }
  if bytes < 10_485_760 {
    let mb = (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))
    return "\(mb) MB"
  }
  let mb = max(1, (bytes + 524_288) / 1_048_576)
  return "\(mb) MB"
}

private func q3ShortPath(_ raw: String) -> String {
  let parts = raw.split(separator: "/").map(String.init)
  guard parts.count > 3 else { return raw }
  return parts.suffix(3).joined(separator: "/")
}
