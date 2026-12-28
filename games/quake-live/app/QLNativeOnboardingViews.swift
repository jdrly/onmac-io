import AppKit
import SwiftUI

enum QLNativeSetupStep: Equatable, Sendable {
  case welcome
  case chooseSource
  case steamAction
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

@MainActor
private enum QLNativeBundleMetadata {
  static let profile = LauncherProfile.ql
  static let workshopURL = URL(string: "https://steamcommunity.com/app/282440/workshop/")!

  static let licenseSpecs: [LauncherLicenseSpec] = [
    LauncherLicenseSpec(
      id: "gpl2",
      title: "ioquakezero",
      subtitle: "GNU General Public License v2",
      versionLine: "Version 2, June 1991",
      filenames: ["ioquakezero-GPL-2.0.txt"]
    ),
    LauncherLicenseSpec(
      id: "lgpl21",
      title: "applauncher",
      subtitle: "GNU Lesser General Public License v2.1",
      versionLine: "Version 2.1, February 1999",
      filenames: ["applauncher-LGPL-2.1.txt"]
    ),
    LauncherLicenseSpec(
      id: "kit",
      title: "Launcher Kit",
      subtitle: "MIT License",
      filenames: ["launcher-kit-MIT.txt"]
    ),
    LauncherLicenseSpec(
      id: "sparkle",
      title: "Sparkle",
      subtitle: "Updater notices",
      filenames: ["Sparkle-LICENSE.txt"]
    ),
    LauncherLicenseSpec(
      id: "barlow",
      title: "Barlow Condensed",
      subtitle: "SIL Open Font License 1.1",
      filenames: ["BarlowCondensed-OFL.txt"]
    ),
    LauncherLicenseSpec(
      id: "sdl3",
      title: "SDL3",
      subtitle: "zlib License",
      filenames: ["SDL3-zlib.txt"]
    ),
  ]

  static let legalModel: LauncherLegalModel = LauncherLegalModel(
    sectionTitle: "Quake Live on Mac",
    notices: LauncherLicenseLoader.loadNotices(specs: licenseSpecs)
  )

  static let engineVersion: String = {
    let candidates = [
      Bundle.main.resourceURL?.appendingPathComponent("VERSION"),
      Kit.resources.appendingPathComponent("VERSION"),
    ].compactMap { $0 }
    for url in candidates {
      if let raw = try? String(contentsOf: url, encoding: .utf8),
         let firstLine = raw.split(separator: "\n").first {
        let token = firstLine.split(separator: ",").first?
          .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if token.lowercased().hasPrefix("ioquakezero ") {
          let version = token.dropFirst("ioquakezero ".count).split(separator: " ").first.map(String.init) ?? ""
          if !version.isEmpty {
            return "ioquakezero \(version)"
          }
        }
      }
    }
    return "ioquakezero"
  }()

  static var installedAppVersion: String? {
    let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
  }
}

@MainActor
struct QLNativeOnboardingWindow: View {
  @ObservedObject var model: QLNativeOnboardingModel
  @ObservedObject private var updateState = LauncherUpdates.state
  @StateObject private var navigation: LauncherNavigationState
  @State private var setupStep: QLNativeSetupStep
  @State private var changingSource: Bool
  @State private var transientNotice: LauncherNotice?
  @State private var noticeTask: Task<Void, Never>?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private let previewOfferVersion: String?
  private let previewReleases: LauncherReleasesModel?
  private let previewNotice: LauncherNotice?

  init(
    model: QLNativeOnboardingModel,
    navigation: LauncherNavigationState? = nil,
    setupStep: QLNativeSetupStep = .welcome,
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

  private var profile: LauncherProfile { QLNativeBundleMetadata.profile }

  private var isBusy: Bool {
    model.fetching || model.playing != nil
  }

  private var offeredVersion: String? {
    previewOfferVersion ?? LauncherUpdates.availableVersion
  }

  private var showUpdateOffer: Bool {
    guard model.hasScript, model.loaded, model.phase == .choices, !isBusy else { return false }
    if previewOfferVersion != nil {
      return !updateState.offerDismissed
    }
    return LauncherUpdates.hasPendingOffer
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
    case .steam: return model.bottleSourceLabel
    case .folder: return model.inUseLabel ?? "Existing Quake Live folder"
    }
  }

  private var activeConfigLabel: String {
    if model.importedConfigFrom != nil {
      return "Imported config"
    }
    if model.homeConfigPresent {
      return "Saved config"
    }
    return "Default config"
  }

  private var fpsChipText: String {
    model.frameCap == .config ? "Config FPS" : "\(model.frameCap.rawValue) FPS"
  }

  private var activeNotice: LauncherNotice? {
    if let previewNotice { return previewNotice }
    if model.phase == .depotGuide && model.copiedFeedback {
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
      offeredVersion: LauncherUpdates.availableVersion
    )
    let snapshot = LauncherSnapshot(
      stage: stage,
      actions: actions,
      settings: buildSettings(),
      legal: QLNativeBundleMetadata.legalModel,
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
    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.phase)
    .background(
      QLNativeWindowLevel(floating: model.isDepotGuide)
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
    .onChange(of: model.phase) { _, phase in
      if phase == .steamPrompt {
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
    switch model.phase {
    case .depotGuide: model.cancelDepotGuide()
    case .steamPrompt: model.dismissSteamPrompt()
    case .choices: break
    }
    if showUpdateOffer { LauncherUpdates.dismissOffer() }
    changingSource = true
    setupStep = .chooseSource
  }

  private func buildStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    if !model.hasScript {
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup unavailable", tone: .danger),
        header: .logo,
        bodyText: model.problem ?? "This copy of \(QLNativeArt.name) is missing its setup configuration and cannot import files.",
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
        bodyText: "Checking your Quake Live files on this Mac."
      )
      let actions = LauncherActionBar(primary: .busy("Checking..."))
      return (stage, actions)
    }

    if model.phase == .depotGuide {
      return depotGuideStageAndActions()
    }

    if model.phase == .steamPrompt {
      return steamPromptStageAndActions()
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
      body = "Quake Live \(version) updates the launcher and game engine. Quake Live will restart to finish the update."
    } else {
      body = "A newer version of Quake Live is available. Quake Live will restart to finish the update."
    }
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: "Launcher update", tone: .accent, badge: version),
      header: .heading("Update available"),
      bodyText: body,
      inlinePill: LauncherInlinePill(title: "Patch notes", symbolName: "doc.text", kind: .patchNotes, action: nil)
    )
    let canInstall = (LauncherUpdates.hasFeed || previewOfferVersion != nil) && !updateState.checking
    let actions = LauncherActionBar(
      primary: .button(
        "Update now",
        icon: LauncherActionIcon("arrow.right", placement: .trailing),
        enabled: canInstall
      ) {
        if navigation.activeDrawer != nil {
          _ = navigation.closeDrawer()
        }
        LauncherUpdates.checkNow()
      },
      secondary: LauncherSecondaryAction(title: "Later") {
        if navigation.activeDrawer == .patchNotes {
          _ = navigation.closeDrawer()
        }
        LauncherUpdates.dismissOffer()
      }
    )
    return (stage, actions)
  }

  private func readyStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let headline: String
    if !model.dataHasBinPk3 {
      headline = "Offline play only (bin.pk3 needed for online servers)"
    } else if model.steamApp == .running {
      headline = "Online servers, Workshop and bot matches"
    } else {
      headline = "Steam needed for online servers and Workshop"
    }

    let footnote: String?
    switch model.steamApp {
    case .running:
      footnote = nil
    case .stopped:
      footnote = "Start Steam for online servers and Workshop, or continue offline when you press Play."
    case .absent:
      footnote = "Install Steam for online servers and Workshop, or play offline with bots."
    }

    let chips: [LauncherSummaryChip] = [
      LauncherSummaryChip(id: "fps", symbolName: "display", text: fpsChipText),
      LauncherSummaryChip(id: "cfg", symbolName: "slider.horizontal.3", text: activeConfigLabel),
    ]

    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dot, label: "Ready to play", tone: .accent, badge: activeSourceBadge),
      header: .logo,
      headline: headline,
      bodyText: model.problem,
      bodyTone: .danger,
      footnoteText: footnote,
      summaryChips: chips
    )

    let secondary: LauncherSecondaryAction?
    switch model.steamApp {
    case .running:
      secondary = LauncherSecondaryAction(title: "Show Steam") {
        model.showSteamApp()
      }
    case .stopped:
      secondary = LauncherSecondaryAction(
        title: model.openingSteam ? "Starting..." : "Open Steam",
        enabled: !model.openingSteam
      ) {
        model.triggerOpenSteam()
      }
    case .absent:
      secondary = LauncherSecondaryAction(title: "Get Steam") {
        model.openGetSteam()
      }
    }

    let canPlay = (model.readyOn.map { model.canPlay($0) && model.looked == nil } ?? model.canPlaySelected) && model.configAction == nil
    let actions = LauncherActionBar(
      primary: .button("Play", icon: LauncherActionIcon("play", placement: .leading), enabled: canPlay) {
        if let active = model.readyOn, model.choice != active {
          model.selectSourceOnly(active)
        }
        model.play()
      },
      secondary: secondary
    )
    return (stage, actions)
  }

  private func steamPromptStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let backAction = LauncherSecondaryAction(title: "Back") {
      model.dismissSteamPrompt()
    }

    switch model.steamApp {
    case .running:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dot, label: "Steam ready", tone: .good, badge: activeSourceBadge),
        header: .heading("Steam is ready"),
        bodyText: model.problem ?? "Steam is open and ready for online Quake Live servers and Steam Workshop.",
        bodyTone: model.problem != nil ? .danger : .muted
      )
      let actions = LauncherActionBar(
        primary: .button("Play", icon: LauncherActionIcon("play", placement: .leading)) {
          model.play()
        },
        secondary: backAction
      )
      return (stage, actions)

    case .stopped:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dot, label: "Steam not running", tone: .warning, badge: activeSourceBadge),
        header: .heading("Open Steam"),
        bodyText: model.problem ?? "Online servers and Steam Workshop need Steam open to sign in. Open Steam now, or continue offline for bot matches and demos.",
        bodyTone: model.problem != nil ? .danger : .muted,
        inlinePill: LauncherInlinePill(title: "Continue offline", symbolName: "play", kind: .action) {
          model.continueOffline()
        }
      )
      let primary: LauncherPrimaryAction = model.openingSteam
        ? .busy("Starting Steam...")
        : .button("Open Steam", icon: LauncherActionIcon("arrow.up.right.square", placement: .leading)) {
          model.triggerOpenSteam()
        }
      return (stage, LauncherActionBar(primary: primary, secondary: backAction))

    case .absent:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dot, label: "Steam not installed", tone: .warning, badge: activeSourceBadge),
        header: .heading("Steam not installed"),
        bodyText: model.problem ?? "Steam was not found in Applications. Install Steam for online play and Workshop, or continue offline for bot matches and demos.",
        bodyTone: model.problem != nil ? .danger : .muted,
        inlinePill: LauncherInlinePill(title: "Continue offline", symbolName: "play", kind: .action) {
          model.continueOffline()
        }
      )
      let actions = LauncherActionBar(
        primary: .button("Get Steam", icon: LauncherActionIcon("arrow.up.right.square", placement: .leading)) {
          model.openGetSteam()
        },
        secondary: backAction
      )
      return (stage, actions)
    }
  }

  private func setupStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    switch setupStep {
    case .welcome:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Quake Live on Mac", tone: .accent),
        header: .logo,
        bodyText: model.problem ?? "Play Quake Live native on Apple silicon. Use your Steam copy or an existing Quake Live folder.",
        bodyTone: model.problem != nil ? .danger : .muted,
        footnoteText: "Independent fan project by \(profile.footerDomain)"
      )
      let actions = LauncherActionBar(
        primary: .button("Get started", icon: LauncherActionIcon("arrow.right", placement: .trailing)) {
          if model.bottleFound && !model.depotFound {
            model.selectSourceOnly(.steam)
          } else if model.depotFound {
            model.selectSourceOnly(.depot)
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
        model.selectSourceOnly(model.bottleFound && !model.depotFound ? .steam : .depot)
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
      if changingSource {
        model.cancelSourceChange()
        changingSource = false
      } else {
        setupStep = .welcome
      }
    }

    if steamSelected {
      if model.bottleFound && (model.choice == .steam || !model.depotFound) {
        let stage = LauncherStageState(
          status: LauncherStageStatus(indicator: .dash, label: "Game files", tone: .accent, badge: model.bottleSourceLabel),
          header: .heading("Quake Live found"),
          bodyText: model.problem ?? "An existing installation was found in \(model.bottleSourceLabel). Copy the game files without changing the original install.",
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: model.bottleDisplayPath.map {
            LauncherInlinePill(title: qlShortPath($0), symbolName: "folder", kind: .verified, action: nil)
          }
        )
        let actions = LauncherActionBar(
          primary: .button(
            model.playsAtOnce ? "Play" : "Import & Play",
            icon: LauncherActionIcon(model.playsAtOnce ? "play" : "arrow.down.to.line", placement: .leading)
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
          bodyText: model.problem ?? "Game files found in your Steam library. Quake Live will copy the game files into its own folder.",
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: model.depotDisplayPath.map {
            LauncherInlinePill(title: qlShortPath($0), symbolName: "checkmark.circle", kind: .verified, action: nil)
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
        bodyText = "Download Quake Live with Steam for Mac. Sign in with an account that owns Quake Live."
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
            model.startSteamDepotGuide()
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
      let foundBody = model.folderHasBinPk3
        ? "Game files found. Quake Live will copy the game files into its own folder."
        : "Game files found (offline only; bin.pk3 is needed for online servers). Quake Live will copy the files into its own folder."
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 1 of 3"),
        header: .heading("Choose game files"),
        bodyText: model.problem ?? foundBody,
        bodyTone: model.problem != nil ? .danger : .muted,
        sourceCards: cards,
        inlinePill: LauncherInlinePill(
          title: qlShortPath(model.folderDisplayPath ?? "pak00.pk3"),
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
        ? "No pak00.pk3 in that folder. Choose a Quake Live folder or select pak00.pk3 directly."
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
        bodyText: model.problem ?? "Choose a Quake Live folder or pak00.pk3. The launcher copies the files and leaves your originals in place.",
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
        bodyText: model.problem ?? "Install Steam for Mac and sign in with the account that owns Quake Live. Return here to open the download guide.",
        bodyTone: model.problem != nil ? .danger : .muted,
        inlinePill: LauncherInlinePill(title: "Open download guide", symbolName: "book", kind: .action) {
          model.startSteamDepotGuide()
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
        bodyText: model.problem ?? "Start Steam and sign in. The launcher will open the console so you can download Quake Live.",
        bodyTone: model.problem != nil ? .danger : .muted,
        inlinePill: LauncherInlinePill(title: "Open download guide", symbolName: "book", kind: .action) {
          model.startSteamDepotGuide()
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
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 2 of 3"),
        header: .heading("Steam is running"),
        bodyText: model.problem ?? "Steam is ready. Open the Steam console to download Quake Live.",
        bodyTone: model.problem != nil ? .danger : .muted
      )
      let actions = LauncherActionBar(
        primary: .button("Download via Steam", icon: LauncherActionIcon("arrow.down.to.line", placement: .leading)) {
          model.startSteamDepotGuide()
        },
        secondary: backAction
      )
      return (stage, actions)
    }
  }

  private func depotGuideStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    if model.using {
      return busyStageAndActions(forceBadge: "Steam")
    }

    let snap = model.depotSnapshot
    let anyActivity = snap.pakBytes > 0 || snap.binPk3Bytes > 0 || snap.webPakBytes > 0 || snap.hasTempFiles
    let heading: String
    if snap.allReady {
      heading = "Files verified"
    } else if anyActivity {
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
      bodyText = "All three game files are verified. Quake Live is ready to import them."
      bodyTone = .muted
    } else if anyActivity {
      bodyText = "Leave Steam open. Quake Live will prepare the game once all three files finish downloading."
      bodyTone = .muted
    } else {
      bodyText = "Copy this command, click the Steam console, then press \u{2318}V and Return."
      bodyTone = .muted
    }

    let pakRow = depotFileRow(
      id: "pak00",
      filename: "baseq3/pak00.pk3",
      done: snap.pakBytes,
      total: snap.pakExpected,
      ready: snap.pakReady,
      verifying: snap.pakBytes == snap.pakExpected && snap.pakBytes > 0,
      hasTempFiles: snap.hasTempFiles
    )
    let binRow = depotFileRow(
      id: "bin",
      filename: "baseq3/bin.pk3",
      done: snap.binPk3Bytes,
      total: snap.binPk3Ready ? snap.binPk3Bytes : QLNativeArt.expectedBinPk3Size,
      ready: snap.binPk3Ready,
      verifying: snap.binPk3Bytes >= QLNativeArt.expectedBinPk3Size && !snap.binPk3Ready,
      hasTempFiles: snap.hasTempFiles
    )
    let webRow = depotFileRow(
      id: "webpak",
      filename: "web.pak",
      done: snap.webPakBytes,
      total: snap.webPakReady ? snap.webPakBytes : QLNativeArt.expectedWebPakSize,
      ready: snap.webPakReady,
      verifying: snap.webPakBytes >= QLNativeArt.expectedWebPakSize && !snap.webPakReady,
      hasTempFiles: snap.hasTempFiles
    )

    let inlinePill: LauncherInlinePill?
    if snap.pakReady && !snap.allReady && snap.pakOnlyStableSeconds >= 10 {
      inlinePill = LauncherInlinePill(title: "Import available files", symbolName: "arrow.down.to.line", kind: .action) {
        model.importDepotAvailable()
      }
    } else if model.steamApp == .stopped {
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

    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: "Steam download", tone: .accent, badge: "Step 3 of 3"),
      header: .heading(heading),
      bodyText: bodyText,
      bodyTone: bodyTone,
      commandBox: LauncherCommandBox(command: QLNativeArt.depotCommand, copied: model.copiedFeedback) {
        model.copyDepotCommand()
      },
      fileChecks: [pakRow, binRow, webRow],
      inlinePill: inlinePill
    )

    let primary: LauncherPrimaryAction
    if model.problem != nil && snap.allReady {
      primary = .button("Retry import", icon: LauncherActionIcon("arrow.clockwise", placement: .leading)) {
        model.importDepotAvailable()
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

  private func depotFileRow(
    id: String,
    filename: String,
    done: Int64,
    total: Int64,
    ready: Bool,
    verifying: Bool,
    hasTempFiles: Bool
  ) -> LauncherFileCheckRow {
    if ready {
      return LauncherFileCheckRow(id: id, filename: filename, statusText: qlFormatBytes(done), state: .done)
    }
    if done > 0 {
      if hasTempFiles {
        return LauncherFileCheckRow(id: id, filename: filename, statusText: qlFormatBytes(done), state: .current)
      }
      if verifying {
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Verifying", state: .current)
      }
      if total > 0 && done < total {
        return LauncherFileCheckRow(
          id: id,
          filename: filename,
          statusText: "\(qlFormatBytes(done)) / \(qlFormatBytes(total))",
          state: .current
        )
      }
      return LauncherFileCheckRow(id: id, filename: filename, statusText: "Downloading", state: .current)
    }
    return LauncherFileCheckRow(id: id, filename: filename, statusText: "Waiting", state: .pending)
  }

  private func busyStageAndActions(forceBadge: String? = nil) -> (LauncherStageState, LauncherActionBar) {
    let progress = model.importProgress
    let fraction: Double?
    let percentText: String?
    let detail: String?
    if let progress, progress.total > 0 {
      let clamped = min(max(Double(progress.done) / Double(progress.total), 0), 1)
      fraction = clamped
      percentText = "\(Int((clamped * 100).rounded()))%"
      detail = "\(qlFormatBytes(progress.done)) of \(qlFormatBytes(progress.total))"
    } else {
      fraction = nil
      percentText = nil
      detail = "Preparing game files..."
    }

    let badge = forceBadge ?? (model.playing == .folder || model.choice == .folder ? "Folder" : "Steam")
    let steps: [LauncherProgressStep] = [
      LauncherProgressStep(id: "verify", title: "Check pak00.pk3, bin.pk3 and web.pak", state: .done),
      LauncherProgressStep(id: "copy", title: "Copy game files", state: .current),
      LauncherProgressStep(id: "save", title: "Save file source", state: .pending),
    ]
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: badge),
      header: .heading("Importing", trailingMetric: percentText),
      progress: LauncherProgressBlock(fraction: fraction, detail: detail, steps: steps)
    )
    return (stage, LauncherActionBar(primary: .busy("Importing...")))
  }

  private func buildSettings() -> LauncherSettingsModel {
    let controlsEnabled = model.loaded && !isBusy
    let configActionsEnabled = model.loaded && model.configAction == nil && !isBusy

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
              error: model.prefsProblem,
              kind: .menu(
                options: QLNativeFrameCap.allCases.map {
                  LauncherMenuOption(id: $0.rawValue, label: $0.label)
                },
                selectionID: model.frameCap.rawValue,
                enabled: controlsEnabled,
                onSelect: { raw in
                  if let cap = QLNativeFrameCap(rawValue: raw) {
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
              subtitle: "Hold Option when opening Quake Live to show the launcher.",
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
        id: "starter-config",
        title: "Starter Config",
        subtitle: "110 FOV, 250 FPS and bright enemies. Backs up existing settings first.",
        kind: .action(
          labels: LauncherActionLabels(idle: "Apply", busy: "Applying..."),
          phase: model.configAction == .applyingStarter ? .busy : (configActionsEnabled ? .idle : .disabled),
          onTap: {
            model.applyStarterConfig { ok in
              if ok { showSavedNotice("Starter Config applied") }
            }
          }
        )
      ),
      LauncherSettingsRow(
        id: "import-config",
        title: "Import config",
        subtitle: model.homeConfigPresent ? "Current config is backed up before replacing." : nil,
        kind: .action(
          labels: LauncherActionLabels(idle: "Import...", busy: "Importing..."),
          phase: model.configAction == .importing ? .busy : (configActionsEnabled ? .idle : .disabled),
          onTap: { model.chooseConfigFolder() }
        )
      ),
    ]

    if let detectedDir = model.detectedConfigDir, detectedDir != model.importedConfigFrom {
      let count = model.detectedConfigCount
      let countText = count == 1 ? "1 .cfg file found." : (count > 0 ? "\(count) .cfg files found." : "Existing config found.")
      let detectedSubtitle = model.homeConfigPresent
        ? "\(countText) Current config is backed up first."
        : countText
      let detectedTitle = model.detectedConfigLabel ?? "Existing config found"
      configRows.append(
        LauncherSettingsRow(
          id: "detected-config",
          title: detectedTitle,
          subtitle: detectedSubtitle,
          kind: .action(
            labels: LauncherActionLabels(idle: "Import Config", busy: "Importing..."),
            phase: model.configAction == .importing ? .busy : (configActionsEnabled ? .idle : .disabled),
            onTap: { model.importDetectedConfig() }
          )
        )
      )
    }

    let configTab = LauncherSettingsTab(
      id: "config",
      title: "Config",
      symbolName: "doc.text",
      minimumButtonWidth: 115,
      sections: [
        LauncherSettingsSection(id: "config-files", title: "Config files", rows: configRows),
      ]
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
              title: "Quake Live data",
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
                phase: isBusy || !model.loaded ? .disabled : .idle,
                onTap: changeSource
              )
            ),
          ]
        ),
        LauncherSettingsSection(
          id: "workshop",
          title: "Workshop",
          rows: [
            LauncherSettingsRow(
              id: "steam-workshop",
              title: "Steam Workshop",
              subtitle: "Subscribed maps and mods load automatically while Steam is running.",
              kind: .action(
                labels: LauncherActionLabels(idle: "Open..."),
                phase: .idle,
                onTap: { _ = model.openURL(QLNativeBundleMetadata.workshopURL) }
              )
            ),
          ]
        ),
        LauncherSettingsSection(
          id: "engine",
          title: "Engine",
          rows: [
            LauncherSettingsRow(
              id: "engine-version",
              title: QLNativeBundleMetadata.engineVersion,
              kind: .value(symbolName: "cpu", tone: .accent)
            ),
          ]
        ),
      ]
    )

    let versionTitle = QLNativeBundleMetadata.installedAppVersion.map { "Quake Live \($0)" } ?? "Quake Live"
    var updateRows: [LauncherSettingsRow] = [
      LauncherSettingsRow(
        id: "current-version",
        title: versionTitle,
        kind: .action(
          labels: LauncherActionLabels(idle: "Check now", busy: "Checking...", disabled: "Unavailable"),
          phase: LauncherUpdates.hasFeed ? (updateState.checking ? .busy : .idle) : .disabled,
          onTap: {
            _ = navigation.closeDrawer()
            LauncherUpdates.checkNow()
          }
        )
      ),
    ]
    if let available = offeredVersion {
      updateRows.append(
        LauncherSettingsRow(
          id: "available-update",
          title: "Quake Live \(available) available",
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

private func qlFormatBytes(_ bytes: Int64) -> String {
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

private func qlShortPath(_ raw: String) -> String {
  let parts = raw.split(separator: "/").map(String.init)
  guard parts.count > 3 else { return raw }
  return parts.suffix(3).joined(separator: "/")
}
