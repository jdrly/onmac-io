import AppKit
import SwiftUI

enum Q2NativeSetupStep: Equatable, Sendable {
  case welcome
  case chooseSource
  case steamAction
}

private struct Q2NativeWindowLevel: NSViewRepresentable {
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
private enum Q2NativeBundleMetadata {
  static let profile = LauncherProfile.q2

  static let licenseSpecs: [LauncherLicenseSpec] = [
    LauncherLicenseSpec(
      id: "gpl2",
      title: "Quake II and Q2PRO",
      subtitle: "GNU General Public License v2",
      versionLine: "Version 2, June 1991",
      filenames: ["Q2PRO-GPL-2.0.txt"]
    ),
    LauncherLicenseSpec(
      id: "lgpl21",
      title: "applauncher",
      subtitle: "GNU Lesser General Public License v2.1",
      versionLine: "Version 2.1, February 1999",
      filenames: ["applauncher-LGPL-2.1.txt"]
    ),
    LauncherLicenseSpec(
      id: "sparkle",
      title: "Sparkle",
      subtitle: "Updater notices",
      filenames: ["Sparkle-LICENSE.txt"]
    ),
    LauncherLicenseSpec(
      id: "sdl2",
      title: "SDL2",
      subtitle: "zlib License",
      filenames: ["SDL2-LICENSE.txt"]
    ),
    LauncherLicenseSpec(
      id: "openal",
      title: "OpenAL Soft",
      subtitle: "GNU Lesser General Public License v2",
      filenames: ["OpenAL-Soft-LGPL.txt"]
    ),
    LauncherLicenseSpec(
      id: "zlib-ng",
      title: "zlib-ng",
      subtitle: "zlib License",
      filenames: ["zlib-ng-LICENSE.md"]
    ),
    LauncherLicenseSpec(
      id: "libpng",
      title: "libpng",
      subtitle: "libpng License",
      filenames: ["libpng-LICENSE.txt"]
    ),
    LauncherLicenseSpec(
      id: "barlow",
      title: "Barlow Condensed",
      subtitle: "SIL Open Font License 1.1",
      filenames: ["BarlowCondensed-OFL.txt"]
    ),
    LauncherLicenseSpec(
      id: "noto",
      title: "Noto Sans Mono",
      subtitle: "SIL Open Font License 1.1",
      filenames: ["NotoSansMono-OFL.txt"]
    ),
    LauncherLicenseSpec(
      id: "chakra",
      title: "Chakra Petch",
      subtitle: "SIL Open Font License 1.1",
      filenames: ["ChakraPetch-OFL.txt"]
    ),
    LauncherLicenseSpec(
      id: "russo",
      title: "Russo One",
      subtitle: "SIL Open Font License 1.1",
      filenames: ["RussoOne-OFL.txt"]
    ),
    LauncherLicenseSpec(
      id: "rajdhani",
      title: "Rajdhani",
      subtitle: "SIL Open Font License 1.1",
      filenames: ["Rajdhani-OFL.txt"]
    ),
  ]

  static let legalModel: LauncherLegalModel = LauncherLegalModel(
    sectionTitle: "Quake II on Mac",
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
        if token.lowercased().hasPrefix("q2pro ") {
          let version = token.dropFirst("q2pro ".count).split(separator: " ").first.map(String.init) ?? ""
          if !version.isEmpty {
            let short = version.count > 12 ? String(version.prefix(8)) : version
            return "Q2PRO \(short)"
          }
        }
      }
    }
    return "Q2PRO r3834"
  }()

  static var installedAppVersion: String? {
    let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
  }
}

@MainActor
struct Q2NativeOnboardingWindow: View {
  @ObservedObject var model: Q2NativeOnboardingModel
  @ObservedObject private var updateState = Q2NativeUpdates.state
  @StateObject private var navigation: LauncherNavigationState
  @State private var setupStep: Q2NativeSetupStep
  @State private var changingSource: Bool
  @State private var transientNotice: LauncherNotice?
  @State private var noticeTask: Task<Void, Never>?

  private let previewOfferVersion: String?
  private let previewReleases: LauncherReleasesModel?
  private let previewNotice: LauncherNotice?

  init(
    model: Q2NativeOnboardingModel,
    navigation: LauncherNavigationState? = nil,
    setupStep: Q2NativeSetupStep = .welcome,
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

  private var profile: LauncherProfile { Q2NativeBundleMetadata.profile }

  private var isBusy: Bool {
    model.fetching || model.playing != nil
  }

  private var offeredVersion: String? {
    previewOfferVersion ?? Q2NativeUpdates.availableVersion
  }

  private var showUpdateOffer: Bool {
    guard model.hasScript, model.loaded, model.phase == .choices, !isBusy else { return false }
    if previewOfferVersion != nil {
      return !updateState.offerDismissed
    }
    return Q2NativeUpdates.hasPendingOffer
  }

  private var activeSourceBadge: String? {
    guard let source = model.readyOn else { return nil }
    switch source {
    case .depot, .steam: return "Steam"
    case .folder: return "Folder"
    case .free: return "1998 Demo"
    }
  }

  private var activeSourceTitle: String {
    guard let source = model.readyOn else { return "Not installed" }
    switch source {
    case .depot: return "Steam for Mac"
    case .steam: return model.steamInstallSourceLabel
    case .folder: return model.inUseLabel ?? "Existing Quake II folder"
    case .free: return "Free 1998 Demo"
    }
  }

  private var activeConfigLabel: String {
    if model.activePreset == .starter {
      return "Starter preset"
    }
    if model.activePreset == .default {
      return "Default preset"
    }
    if model.importedConfigFrom != nil {
      return "Imported config"
    }
    return "Default config"
  }

  private var fpsChipText: String {
    model.frameCap == .uncapped ? "Uncapped" : "\(model.frameCap.rawValue) FPS"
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
      offeredVersion: Q2NativeUpdates.availableVersion
    )
    let snapshot = LauncherSnapshot(
      stage: stage,
      actions: actions,
      settings: buildSettings(),
      legal: Q2NativeBundleMetadata.legalModel,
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
      Q2NativeWindowLevel(floating: model.isDepotGuide)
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

  private func buildStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    if !model.hasScript {
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup unavailable", tone: .danger),
        header: .logo,
        bodyText: model.problem ?? "This copy of \(Q2NativeArt.name) is missing its setup configuration and cannot import files.",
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
        bodyText: "Checking your Quake II files on this Mac."
      )
      let actions = LauncherActionBar(primary: .busy("Checking..."))
      return (stage, actions)
    }

    if model.phase == .depotGuide {
      return depotGuideStageAndActions()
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
      body = "Quake II \(version) updates the launcher and game engine. Quake II will restart to finish the update."
    } else {
      body = "A newer version of Quake II is available. Quake II will restart to finish the update."
    }
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: "Launcher update", tone: .accent, badge: version),
      header: .heading("Update available"),
      bodyText: body,
      inlinePill: LauncherInlinePill(title: "Patch notes", symbolName: "doc.text", kind: .patchNotes, action: nil)
    )
    let canInstall = (Q2NativeUpdates.hasFeed || previewOfferVersion != nil) && !updateState.checking
    let actions = LauncherActionBar(
      primary: .button(
        "Update now",
        icon: LauncherActionIcon("arrow.right", placement: .trailing),
        enabled: canInstall
      ) {
        if navigation.activeDrawer != nil {
          _ = navigation.closeDrawer()
        }
        Q2NativeUpdates.checkNow()
      },
      secondary: LauncherSecondaryAction(title: "Later") {
        if navigation.activeDrawer == .patchNotes {
          _ = navigation.closeDrawer()
        }
        Q2NativeUpdates.dismissOffer()
      }
    )
    return (stage, actions)
  }

  private func readyStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let isFreeDemo = model.readyOn == .free
    let headline: String
    if isFreeDemo {
      headline = "1998 Demo (3 maps, offline)"
    } else if !model.installedExtras.isEmpty {
      headline = "Full game + \(Q2NativeArt.formatExtrasList(model.installedExtras))"
    } else {
      headline = "Full game and online multiplayer"
    }
    let chips: [LauncherSummaryChip] = [
      LauncherSummaryChip(id: "fps", symbolName: "display", text: fpsChipText),
      LauncherSummaryChip(id: "cfg", symbolName: "slider.horizontal.3", text: activeConfigLabel),
    ]
    let inlinePill: LauncherInlinePill?
    if isFreeDemo {
      inlinePill = LauncherInlinePill(title: "Use full game files", symbolName: "folder", kind: .action) {
        model.selectSourceOnly(model.steamInstallFound ? .steam : .depot)
        changingSource = true
        setupStep = .chooseSource
      }
    } else if !model.availableExtrasToImport.isEmpty {
      let names = Q2NativeArt.formatExtrasList(model.availableExtrasToImport)
      inlinePill = LauncherInlinePill(
        title: "Import \(names)",
        symbolName: "arrow.down.to.line",
        kind: .action,
        enabled: !model.isConfigBusy
      ) {
        model.importExtras()
      }
    } else if !model.pendingExtrasToDownload.isEmpty {
      let names = Q2NativeArt.formatExtrasList(model.pendingExtrasToDownload)
      inlinePill = LauncherInlinePill(
        title: "Steam downloading \(names)...",
        symbolName: "arrow.down.circle",
        kind: .verified,
        enabled: false
      )
    } else {
      inlinePill = nil
    }
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dot, label: "Ready to play", tone: .accent, badge: activeSourceBadge),
      header: .logo,
      headline: headline,
      bodyText: model.problem,
      bodyTone: .danger,
      summaryChips: chips,
      inlinePill: inlinePill
    )
    let secondary: LauncherSecondaryAction?
    if (model.readyOn == .depot || model.readyOn == .steam) && model.steamApp != .absent {
      secondary = LauncherSecondaryAction(title: "Show Steam") {
        model.showSteamApp()
      }
    } else {
      secondary = nil
    }
    let canPlay = (model.readyOn != nil || model.canPlaySelected) && !model.isConfigBusy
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

  private func setupStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    switch setupStep {
    case .welcome:
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Quake II on Mac", tone: .accent),
        header: .logo,
        bodyText: model.problem ?? "Play Quake II natively on Apple silicon. Use your full game files or try the free 1998 demo.",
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
      LauncherSourceCard(
        id: "demo",
        title: "1998 Demo",
        symbolName: "globe",
        selected: model.choice == .free
      ) {
        model.selectSourceOnly(.free)
      },
    ]

    let backAction = LauncherSecondaryAction(title: "Back") {
      if changingSource, let active = model.readyOn {
        model.selectSourceOnly(active)
        changingSource = false
      } else {
        setupStep = .welcome
      }
    }

    if steamSelected {
      if model.steamInstallFound {
        let stage = LauncherStageState(
          status: LauncherStageStatus(indicator: .dash, label: "Game files", tone: .accent, badge: model.steamInstallSourceLabel),
          header: .heading("Quake II found"),
          bodyText: model.problem ?? "An existing Steam installation was found in \(model.steamInstallSourceLabel). Copy the full game without changing the original files.",
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: model.steamInstallDisplayPath.map {
            LauncherInlinePill(title: q2ShortPath($0), symbolName: "folder", kind: .verified, action: nil)
          }
        )
        let actions = LauncherActionBar(
          primary: .button("Import & Play", icon: LauncherActionIcon("arrow.down.to.line", placement: .leading)) {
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
          bodyText: model.problem ?? "Full game found in your Steam library. Quake II will copy the game files into its own folder.",
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: model.depotDisplayPath.map {
            LauncherInlinePill(title: q2ShortPath($0), symbolName: "checkmark.circle", kind: .verified, action: nil)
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
        bodyText = "Download the full game with Steam for Mac (about 4 GB). Sign in with an account that owns Quake II."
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

    if model.choice == .folder {
      switch model.folderState {
      case "ok":
        let foundBody: String
        if let problem = model.problem {
          foundBody = problem
        } else if !model.folderExtras.isEmpty {
          foundBody = "Game files and \(Q2NativeArt.formatExtrasList(model.folderExtras)) found. Quake II will copy them into its own folder."
        } else {
          foundBody = "Full game found. Quake II will copy the game files into its own folder."
        }
        let stage = LauncherStageState(
          status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 1 of 3"),
          header: .heading("Choose game files"),
          bodyText: foundBody,
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: LauncherInlinePill(
            title: q2ShortPath(model.folderDisplayPath ?? "baseq2/pak0.pak"),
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
          ? "No Quake II files (baseq2/pak0.pak) in that folder. Choose your Quake II folder, baseq2, or pak0.pak."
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
          bodyText: model.problem ?? "Choose a Quake II folder, baseq2, or pak0.pak. The launcher copies the files and leaves your originals in place.",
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

    let freeErr = model.problem ?? (model.freeState == "failed" && !model.freeMessage.isEmpty ? model.freeMessage : nil)
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 1 of 3"),
      header: .heading("Choose game files"),
      bodyText: freeErr ?? "Play id's 1998 demo for free (3 maps, offline only).",
      bodyTone: freeErr != nil ? .danger : .muted,
      sourceCards: cards
    )
    let freeTitle = model.playsAtOnce || model.freeState == "ready" ? "Play" : "Download & Play"
    let actions = LauncherActionBar(
      primary: .button(
        freeTitle,
        icon: LauncherActionIcon(freeTitle == "Play" ? "play" : "arrow.right", placement: freeTitle == "Play" ? .leading : .trailing),
        enabled: model.loaded && !model.isConfigBusy
      ) {
        model.play()
      },
      secondary: backAction
    )
    return (stage, actions)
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
        bodyText: model.problem ?? "Install Steam for Mac and sign in with the account that owns Quake II. Return here to open the download guide.",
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
        bodyText: model.problem ?? "Start Steam and sign in. The launcher will open the console so you can download the original Quake II files.",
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
        bodyText: model.problem ?? "Steam is ready. Open the Steam console to download the original Quake II files.",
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
      bodyText = "All three baseq2 files are verified. Quake II is ready to import them."
      bodyTone = .muted
    } else if snap.presentPaks > 0 || snap.hasTempFiles {
      bodyText = "Leave Steam open. Quake II will prepare the game as soon as baseq2 finishes downloading."
      bodyTone = .muted
    } else {
      bodyText = "Copy this command, click the Steam console, then press \u{2318}V and Return. Steam downloads about 4 GB; Quake II uses 0.4 GB."
      bodyTone = .muted
    }

    var fileChecks: [LauncherFileCheckRow] = [
      depotFileRow(id: "pak0", filename: "baseq2/pak0.pak", present: snap.pak0Present, valid: snap.pak0Valid, fallbackIndex: 1, snap: snap),
      depotFileRow(id: "pak1", filename: "baseq2/pak1.pak", present: snap.pak1Present, valid: snap.pak1Valid, fallbackIndex: 2, snap: snap),
      depotFileRow(id: "pak2", filename: "baseq2/pak2.pak", present: snap.pak2Present, valid: snap.pak2Valid, fallbackIndex: 3, snap: snap),
    ]
    if snap.hasExtrasActivity {
      let allExtrasDone = snap.extrasComplete.count == Q2NativeArt.extrasOrder.count && snap.extrasPending.isEmpty
      let extrasStatus = allExtrasDone
        ? (snap.extrasBytes > 0 ? q2FormatBytes(snap.extrasBytes) : "3 of 3")
        : "\(snap.extrasComplete.count) of \(Q2NativeArt.extrasOrder.count)"
      fileChecks.append(
        LauncherFileCheckRow(
          id: "extras",
          filename: "rogue, xatrix, ctf",
          statusText: extrasStatus,
          state: allExtrasDone ? .done : .current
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

    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: "Steam download", tone: .accent, badge: "Step 3 of 3"),
      header: .heading(heading),
      bodyText: bodyText,
      bodyTone: bodyTone,
      commandBox: LauncherCommandBox(command: Q2NativeArt.depotCommand, copied: model.copiedFeedback) {
        model.copyDepotCommand()
      },
      fileChecks: fileChecks,
      inlinePill: inlinePill
    )

    let primary: LauncherPrimaryAction
    if model.problem != nil && snap.allReady {
      primary = .button("Retry import", icon: LauncherActionIcon("arrow.clockwise", placement: .leading)) {
        model.retryDepotImport()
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
    present: Bool?,
    valid: Bool?,
    fallbackIndex: Int,
    snap: Q2NativeDepotSnapshot
  ) -> LauncherFileCheckRow {
    if snap.allReady || valid == true || (valid == nil && snap.validPaks >= fallbackIndex) {
      return LauncherFileCheckRow(id: id, filename: filename, statusText: "Verified", state: .done)
    }
    let isPresent = present ?? (snap.presentPaks >= fallbackIndex)
    if isPresent {
      if snap.hasTempFiles {
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Downloading", state: .current)
      }
      if snap.hasInvalidPaks && valid != true {
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Invalid", state: .failed)
      }
      return LauncherFileCheckRow(id: id, filename: filename, statusText: snap.filesReady ? "Verifying" : "Downloading", state: .current)
    }
    if fallbackIndex > 1 && (snap.hasTempFiles || snap.validPaks >= fallbackIndex - 1) {
      return LauncherFileCheckRow(id: id, filename: filename, statusText: "Downloading", state: .current)
    }
    return LauncherFileCheckRow(id: id, filename: filename, statusText: "Waiting", state: .pending)
  }

  private func busyStageAndActions(forceBadge: String? = nil) -> (LauncherStageState, LauncherActionBar) {
    if model.isDownloadingFree {
      let progress = model.freeProgress
      let fraction: Double?
      let percentText: String?
      let detail: String?
      if let progress, progress.total > 0 {
        let clamped = min(max(Double(progress.done) / Double(progress.total), 0), 1)
        fraction = clamped
        percentText = "\(Int((clamped * 100).rounded()))%"
        detail = "\(q2FormatBytes(progress.done)) of \(q2FormatBytes(progress.total))"
      } else {
        fraction = nil
        percentText = nil
        detail = "Preparing 1998 Demo files..."
      }
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "1998 Demo"),
        header: .heading("Downloading Demo", trailingMetric: percentText),
        bodyText: "Downloading id's 1998 Quake II demo (3 maps, offline only).",
        progress: LauncherProgressBlock(fraction: fraction, detail: detail)
      )
      return (stage, LauncherActionBar(primary: .busy("Downloading...")))
    }

    if model.importingExtras || model.busyState == "import-extras" {
      let progress = model.importProgress
      let fraction = progress.flatMap { $0.total > 0 ? min(max(Double($0.done) / Double($0.total), 0), 1) : nil }
      let percentText = fraction.map { "\(Int(($0 * 100).rounded()))%" }
      let detail = progress.map { "\(q2FormatBytes($0.done)) of \(q2FormatBytes($0.total))" } ?? "Copying expansion files..."
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Expansions", tone: .accent, badge: "Steam"),
        header: .heading("Importing expansions", trailingMetric: percentText),
        progress: LauncherProgressBlock(fraction: fraction, detail: detail)
      )
      return (stage, LauncherActionBar(primary: .busy("Importing...")))
    }

    if model.removingDepot {
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Cleanup", tone: .accent, badge: "Steam"),
        header: .heading("Removing download"),
        progress: LauncherProgressBlock(fraction: nil, detail: "Moving Steam's download to the Trash...")
      )
      return (stage, LauncherActionBar(primary: .busy("Removing...")))
    }

    let progress = model.importProgress
    let fraction: Double?
    let percentText: String?
    let detail: String?
    if let progress, progress.total > 0 {
      let clamped = min(max(Double(progress.done) / Double(progress.total), 0), 1)
      fraction = clamped
      percentText = "\(Int((clamped * 100).rounded()))%"
      detail = "\(q2FormatBytes(progress.done)) of \(q2FormatBytes(progress.total))"
    } else {
      fraction = nil
      percentText = nil
      detail = "Preparing game files..."
    }

    let badge = forceBadge ?? (model.playing == .folder || model.choice == .folder ? "Folder" : "Steam")
    let steps: [LauncherProgressStep] = [
      LauncherProgressStep(id: "verify", title: "Check baseq2 pak files", state: .done),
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
    let configActionsEnabled = model.loaded && !model.isConfigBusy && !isBusy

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
              subtitle: "Physics tick runs at 125 Hz; render FPS is independent.",
              error: model.prefsProblem,
              kind: .menu(
                options: Q2NativeFrameCap.allCases.map {
                  LauncherMenuOption(id: $0.rawValue, label: $0.label)
                },
                selectionID: model.frameCap.rawValue,
                enabled: controlsEnabled,
                onSelect: { raw in
                  if let cap = Q2NativeFrameCap(rawValue: raw) {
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
              subtitle: "Hold Option when opening Quake II to show the launcher.",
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
        detectedTitle = "\(label) found"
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

    func presetPhase(_ preset: Q2NativePreset) -> LauncherRowActionPhase {
      if model.applyingPreset == preset {
        return .busy
      }
      if model.activePreset == preset {
        return .applied
      }
      if model.canApplyDefaults {
        return .idle
      }
      return .disabled
    }

    let configTab = LauncherSettingsTab(
      id: "config",
      title: "Config",
      symbolName: "doc.text",
      minimumButtonWidth: 115,
      sections: [
        LauncherSettingsSection(id: "config-files", title: "Config files", rows: configRows),
        LauncherSettingsSection(
          id: "presets",
          title: "Presets",
          rows: [
            LauncherSettingsRow(
              id: "preset-default",
              title: "Default",
              subtitle: "Clean Q2PRO defaults with standard controls and display settings.",
              kind: .action(
                labels: LauncherActionLabels(idle: "Apply", busy: "Applying...", applied: "Applied"),
                phase: presetPhase(.default),
                onTap: { model.applyDefaults(.default) }
              )
            ),
            LauncherSettingsRow(
              id: "preset-starter",
              title: "Starter",
              subtitle: "Tuned starter config with modern controls, HUD and online netcode.",
              kind: .action(
                labels: LauncherActionLabels(idle: "Apply", busy: "Applying...", applied: "Applied"),
                phase: presetPhase(.starter),
                onTap: { model.applyDefaults(.starter) }
              )
            ),
          ]
        ),
      ]
    )

    var gameRows: [LauncherSettingsRow] = [
      LauncherSettingsRow(
        id: "source-name",
        title: activeSourceTitle,
        kind: .value(
          symbolName: model.readyOn != nil ? "checkmark.circle" : "circle.dashed",
          tone: model.readyOn != nil ? .accent : .muted
        )
      ),
      LauncherSettingsRow(
        id: "game-folder",
        title: "Quake II folder",
        kind: .action(
          labels: LauncherActionLabels(idle: "Open Folder"),
          phase: model.homeDir != nil ? .idle : .disabled,
          onTap: { model.openGameFolder() }
        )
      ),
      LauncherSettingsRow(
        id: "game-source",
        title: "Game source",
        kind: .action(
          labels: LauncherActionLabels(idle: "Change..."),
          phase: isBusy ? .disabled : .idle,
          onTap: {
            _ = navigation.closeDrawer()
            changingSource = true
            setupStep = .chooseSource
          }
        )
      ),
    ]

    if model.showExpansionsRow {
      let available = model.availableExtrasToImport
      let pending = model.pendingExtrasToDownload
      let installed = model.installedExtras
      if !available.isEmpty {
        gameRows.append(
          LauncherSettingsRow(
            id: "expansions",
            title: "Expansions",
            subtitle: "\(Q2NativeArt.formatExtrasList(available)) found.",
            kind: .action(
              labels: LauncherActionLabels(idle: "Import", busy: "Importing..."),
              phase: model.importingExtras ? .busy : (configActionsEnabled ? .idle : .disabled),
              onTap: { model.importExtras() }
            )
          )
        )
      } else if !pending.isEmpty {
        gameRows.append(
          LauncherSettingsRow(
            id: "expansions",
            title: "Expansions",
            subtitle: "Steam is downloading \(Q2NativeArt.formatExtrasList(pending)).",
            kind: .value(text: "Downloading...", tone: .muted)
          )
        )
      } else if !installed.isEmpty {
        gameRows.append(
          LauncherSettingsRow(
            id: "expansions",
            title: "Expansions",
            subtitle: "\(Q2NativeArt.formatExtrasList(installed)) ready for servers.",
            kind: .value(text: "Imported", symbolName: "checkmark.circle", tone: .good)
          )
        )
      }
    }

    if model.depotRemovable {
      gameRows.append(
        LauncherSettingsRow(
          id: "remove-depot",
          title: "Steam download",
          subtitle: "Move Steam's \(Q2NativeOnboardingModel.formatGigabytes(model.depotTotalBytes)) download to Trash. Quake II keeps its own copy.",
          kind: .action(
            labels: LauncherActionLabels(idle: "Remove...", busy: "Removing..."),
            phase: model.removingDepot ? .busy : (configActionsEnabled ? .idle : .disabled),
            onTap: { model.removeDepotDownload() }
          )
        )
      )
    }

    let gameTab = LauncherSettingsTab(
      id: "game",
      title: "Game",
      symbolName: "gamecontroller",
      minimumButtonWidth: 115,
      sections: [
        LauncherSettingsSection(id: "game-files", title: "Game files", rows: gameRows),
        LauncherSettingsSection(
          id: "engine",
          title: "Engine",
          rows: [
            LauncherSettingsRow(
              id: "engine-version",
              title: Q2NativeBundleMetadata.engineVersion,
              kind: .value(symbolName: "cpu", tone: .accent)
            ),
          ]
        ),
      ]
    )

    let versionTitle = Q2NativeBundleMetadata.installedAppVersion.map { "Quake II \($0)" } ?? "Quake II"
    var updateRows: [LauncherSettingsRow] = [
      LauncherSettingsRow(
        id: "current-version",
        title: versionTitle,
        kind: .action(
          labels: LauncherActionLabels(idle: "Check now", busy: "Checking...", disabled: "Unavailable"),
          phase: Q2NativeUpdates.hasFeed ? (updateState.checking ? .busy : .idle) : .disabled,
          onTap: {
            _ = navigation.closeDrawer()
            Q2NativeUpdates.checkNow()
          }
        )
      ),
    ]
    if let available = offeredVersion {
      updateRows.append(
        LauncherSettingsRow(
          id: "available-update",
          title: "Quake II \(available) available",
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

private func q2FormatBytes(_ bytes: Int64) -> String {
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

private func q2ShortPath(_ raw: String) -> String {
  let parts = raw.split(separator: "/").map(String.init)
  guard parts.count > 3 else { return raw }
  return parts.suffix(3).joined(separator: "/")
}
