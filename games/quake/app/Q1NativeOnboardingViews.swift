import AppKit
import SwiftUI

enum Q1NativeSetupStep: Equatable, Sendable {
  case welcome
  case chooseSource
  case steamAction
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

@MainActor
enum Q1NativeBundleMetadata {
  static let profile = LauncherProfile.q1

  static let licenseSpecs: [LauncherLicenseSpec] = [
    LauncherLicenseSpec(
      id: "gpl2",
      title: "Quake and ezQuake",
      subtitle: "GNU General Public License v2",
      versionLine: "Version 2, June 1991",
      filenames: ["ezQuake-GPL-2.0.txt"]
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
      id: "barlow",
      title: "Barlow Condensed",
      subtitle: "SIL Open Font License 1.1",
      filenames: ["BarlowCondensed-OFL.txt"]
    ),
    LauncherLicenseSpec(
      id: "sdl2",
      title: "SDL2",
      subtitle: "zlib License",
      filenames: ["SDL2-zlib.txt"]
    ),
  ]

  static let ironwailSpecs: [LauncherLicenseSpec] = [
    LauncherLicenseSpec(
      id: "ironwail",
      title: "Ironwail and iwmtl",
      subtitle: "GNU General Public License v2",
      versionLine: "Version 2, June 1991",
      filenames: ["Ironwail-GPL-2.0.txt"]
    ),
    LauncherLicenseSpec(
      id: "mpg123",
      title: "libmpg123",
      subtitle: "GNU Lesser General Public License v2.1",
      versionLine: "Version 2.1, February 1999",
      filenames: ["libmpg123-LGPL-2.1.txt"]
    ),
    LauncherLicenseSpec(
      id: "ogg",
      title: "libogg",
      subtitle: "BSD 3-Clause License",
      filenames: ["libogg-BSD.txt"]
    ),
    LauncherLicenseSpec(
      id: "vorbis",
      title: "libvorbis",
      subtitle: "BSD 3-Clause License",
      filenames: ["libvorbis-BSD.txt"]
    ),
    LauncherLicenseSpec(
      id: "flac",
      title: "libFLAC",
      subtitle: "BSD 3-Clause License",
      filenames: ["libFLAC-BSD.txt"]
    ),
    LauncherLicenseSpec(
      id: "opus",
      title: "libopus",
      subtitle: "BSD 3-Clause License",
      filenames: ["libopus-BSD.txt"]
    ),
    LauncherLicenseSpec(
      id: "opusfile",
      title: "libopusfile",
      subtitle: "BSD 3-Clause License",
      filenames: ["libopusfile-BSD.txt"]
    ),
    LauncherLicenseSpec(
      id: "xmp",
      title: "libxmp",
      subtitle: "MIT License",
      filenames: ["libxmp-MIT.txt"]
    ),
    LauncherLicenseSpec(
      id: "prowizard",
      title: "Pro-Wizard",
      subtitle: "MIT License",
      filenames: ["prowizard-MIT.txt"]
    ),
    LauncherLicenseSpec(
      id: "miniz",
      title: "miniz",
      subtitle: "MIT License",
      filenames: ["miniz-MIT.txt"]
    ),
    LauncherLicenseSpec(
      id: "jsmn",
      title: "jsmn",
      subtitle: "MIT License",
      filenames: ["jsmn-MIT.txt"]
    ),
    LauncherLicenseSpec(
      id: "stb",
      title: "stb",
      subtitle: "MIT License",
      filenames: ["stb-MIT.txt"]
    ),
    LauncherLicenseSpec(
      id: "lodepng",
      title: "LodePNG",
      subtitle: "zlib License",
      filenames: ["lodepng-zlib.txt"]
    ),
    LauncherLicenseSpec(
      id: "strlcpy",
      title: "strlcpy and strlcat",
      subtitle: "ISC License",
      filenames: ["strlcpy-ISC.txt"]
    ),
    LauncherLicenseSpec(
      id: "yuv2rgb",
      title: "yuv2rgb",
      subtitle: "BSD 3-Clause License",
      filenames: ["yuv2rgb-BSD.txt"]
    ),
  ]

  static let legalModel: LauncherLegalModel = LauncherLegalModel(
    sectionTitle: "Quake on Mac",
    notices: LauncherLicenseLoader.loadNotices(
      specs: licenseSpecs + (engineVersions.contains { $0.hasPrefix("Ironwail ") } ? ironwailSpecs : [])
    )
  )

  static let engineVersions: [String] = {
    let candidates = [
      Bundle.main.resourceURL?.appendingPathComponent("VERSION"),
      Kit.resources.appendingPathComponent("VERSION"),
    ].compactMap { $0 }
    for url in candidates {
      guard let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }
      let engines = raw.split(separator: "\n").compactMap(engineVersion)
      if !engines.isEmpty { return engines }
    }
    return ["ezQuake 3.6.9"]
  }()

  private nonisolated static func engineVersion(line: Substring) -> String? {
    let words = line.prefix { $0 != "," }.split(separator: " ")
    guard words.count > 1 else { return nil }
    switch words[0].lowercased() {
    case "ezquake": return "ezQuake \(words[1])"
    case "ironwail": return "Ironwail \(words[1].trimmingPrefix("v"))"
    default: return nil
    }
  }

  static var installedAppVersion: String? {
    let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? nil : trimmed
  }
}

private struct Q1NativeModeSwitcher: View {
  let isSingle: Bool
  let select: @MainActor (Bool) -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.isEnabled) private var enabled
  @FocusState private var focused: Bool?
  @State private var hovered: Bool?

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    HStack(spacing: 2) {
      segment("Single Player", single: true)
      segment("QuakeWorld", single: false)
    }
    .padding(3)
    .background(shape.fill(Color.black.opacity(0.32)))
    .overlay(shape.strokeBorder(palette.controlBorder(increasedContrast: contrast == .increased)))
    .opacity(enabled ? 1 : 0.45)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Game mode")
    .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
      let single = press.key == .leftArrow
      focused = single
      select(single)
      return .handled
    }
  }

  private func segment(_ title: String, single: Bool) -> some View {
    let selected = single == isSingle
    let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
    return Button {
      select(single)
    } label: {
      Text(title)
        .font(.system(size: 14, weight: selected ? .semibold : .medium))
        .foregroundStyle(selected ? palette.textPrimary : palette.textMuted)
        .frame(maxWidth: .infinity, minHeight: 32)
        .background(shape.fill(selected ? palette.toggleOn.opacity(0.5) : .clear))
        .background(shape.fill(enabled && hovered == single ? palette.controlFill(increasedContrast: false) : .clear))
        .overlay(shape.strokeBorder(selected ? palette.buttonStroke : .clear))
        .overlay(shape.strokeBorder(focused == single ? palette.accent : .clear, lineWidth: 2))
        .contentShape(shape)
    }
    .buttonStyle(.plain)
    .focused($focused, equals: single)
    .focusEffectDisabled()
    .onHover { inside in
      if inside { hovered = single }
      else if hovered == single { hovered = nil }
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

@MainActor
struct Q1NativeOnboardingWindow: View {
  @ObservedObject var model: Q1NativeOnboardingModel
  @ObservedObject private var updateState = Q1NativeUpdates.state
  @StateObject private var navigation: LauncherNavigationState
  @State private var setupStep: Q1NativeSetupStep
  @State private var changingSource: Bool
  @State private var transientNotice: LauncherNotice?
  @State private var noticeTask: Task<Void, Never>?

  private let previewOfferVersion: String?
  private let previewReleases: LauncherReleasesModel?
  private let previewNotice: LauncherNotice?

  init(
    model: Q1NativeOnboardingModel,
    navigation: LauncherNavigationState? = nil,
    setupStep: Q1NativeSetupStep = .welcome,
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

  private var profile: LauncherProfile { Q1NativeBundleMetadata.profile }

  private var isBusy: Bool {
    model.fetching || model.playing != nil
  }

  private var offeredVersion: String? {
    previewOfferVersion ?? Q1NativeUpdates.availableVersion
  }

  private var showUpdateOffer: Bool {
    guard model.hasScript, model.loaded, model.phase == .choices, !isBusy else { return false }
    if previewOfferVersion != nil {
      return !updateState.offerDismissed
    }
    return Q1NativeUpdates.hasPendingOffer
  }

  private var activeSourceBadge: String? {
    if model.isSingle { return singleBadge }
    guard let source = model.readyOn else { return nil }
    switch source {
    case .depot, .steam: return "Steam"
    case .folder: return "Folder"
    case .free: return "nQuake"
    }
  }

  private var singleBadge: String? {
    guard model.singleReady, case .single(let flavor, _) = model.singleGame else { return nil }
    return flavor.label
  }

  private var modeSwitcher: AnyView {
    AnyView(Q1NativeModeSwitcher(isSingle: model.isSingle, select: selectMode))
  }

  private func selectMode(single: Bool) {
    guard single != model.isSingle, !isBusy else { return }
    resetSetup()
    if single {
      model.chooseSinglePlayer()
    } else {
      model.choose(.quakeWorld)
    }
  }

  private func resetSetup() {
    changingSource = false
    setupStep = .welcome
    model.dropSingleProbe()
  }

  private var activeSourceTitle: String {
    guard let source = model.readyOn else { return "Not installed" }
    switch source {
    case .depot: return "Steam for Mac"
    case .steam: return model.steamInstallSourceLabel
    case .folder: return model.inUseLabel ?? "Existing Quake folder"
    case .free: return "nQuake Shareware (Free)"
    }
  }

  private var activeConfigLabel: String {
    if model.importedConfigFrom != nil {
      return "Imported config"
    }
    if model.proDefaultsApplied {
      return "Pro Defaults"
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
      offeredVersion: Q1NativeUpdates.availableVersion
    )
    let snapshot = LauncherSnapshot(
      stage: stage,
      actions: actions,
      settings: buildSettings(),
      legal: Q1NativeBundleMetadata.legalModel,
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
      Q1NativeWindowLevel(floating: model.isDepotGuide)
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
    .onChange(of: model.importingSingle) { _, importing in
      if !importing && model.singleReady && model.problem == nil {
        resetSetup()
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
    if showUpdateOffer { Q1NativeUpdates.dismissOffer() }
    model.choose(.quakeWorld)
    changingSource = true
    setupStep = .chooseSource
  }

  private func buildStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    if !model.hasScript {
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup unavailable", tone: .danger),
        header: .logo,
        bodyText: model.problem ?? "This copy of \(Q1NativeArt.name) is missing its setup configuration and cannot import files.",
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
        bodyText: "Checking your Quake files on this Mac."
      )
      let actions = LauncherActionBar(primary: .busy("Checking..."))
      return (stage, actions)
    }

    if model.starting {
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .spinner, label: "Starting", tone: .accent, badge: activeSourceBadge),
        header: .logo,
        bodyText: "Saving your settings before Quake starts."
      )
      return (stage, LauncherActionBar(primary: .busy("Starting Quake...")))
    }

    if model.singleImportRunning {
      return singleImportStageAndActions()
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

    if model.isSingle {
      switch setupStep {
      case .welcome: return singleStageAndActions()
      case .chooseSource: return singleSourceStageAndActions()
      case .steamAction: return steamActionStageAndActions()
      }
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
      body = "Quake \(version) updates the launcher and game engine. Quake will restart to finish the update."
    } else {
      body = "A newer version of Quake is available. Quake will restart to finish the update."
    }
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: "Launcher update", tone: .accent, badge: version),
      header: .heading("Update available"),
      bodyText: body,
      inlinePill: LauncherInlinePill(title: "Patch notes", symbolName: "doc.text", kind: .patchNotes, action: nil)
    )
    let canInstall = (Q1NativeUpdates.hasFeed || previewOfferVersion != nil) && !updateState.checking
    let actions = LauncherActionBar(
      primary: .button(
        "Update now",
        icon: LauncherActionIcon("arrow.right", placement: .trailing),
        enabled: canInstall
      ) {
        if navigation.activeDrawer != nil {
          _ = navigation.closeDrawer()
        }
        Q1NativeUpdates.checkNow()
      },
      secondary: LauncherSecondaryAction(title: "Later") {
        if navigation.activeDrawer == .patchNotes {
          _ = navigation.closeDrawer()
        }
        Q1NativeUpdates.dismissOffer()
      }
    )
    return (stage, actions)
  }

  private func singleStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let single = model.single
    let game = model.singleGame
    let ready = single.installed.contains(game)
    let found = model.singleImportArguments != nil
    let summary = single.isKnown ? single.summary(of: game) : "Your single player files could not be checked."
    let stage = LauncherStageState(
      status: LauncherStageStatus(
        indicator: ready ? .dot : .dash,
        label: ready ? "Ready to play" : found ? "Game files found" : "Game files needed",
        tone: .accent,
        badge: singleBadge
      ),
      header: .logo,
      pinnedContent: modeSwitcher,
      customContent: AnyView(
        VStack(alignment: .leading, spacing: 12) {
          LauncherMenuControl(
            width: LauncherShellMetrics.stageWidth,
            id: "campaign",
            title: "Campaign or mod",
            options: single.entries(keeping: game).map { LauncherMenuOption(id: $0.game.id, label: $0.title) },
            selectionID: game.id,
            enabled: true
          ) { id in
            if let choice = Q1NativeGame(id) { model.choose(choice) }
          }
          Text(model.problem ?? summary)
            .font(.system(size: 14.5, weight: .regular))
            .lineSpacing(4)
            .foregroundStyle((model.problem == nil && single.isKnown ? LauncherTone.muted : .danger).color(in: profile.palette))
            .fixedSize(horizontal: false, vertical: true)
        }
      )
    )
    if ready || found {
      return (stage, LauncherActionBar(
        primary: .button(
          ready ? "Play" : "Import & Play",
          icon: LauncherActionIcon(ready ? "play" : "arrow.down.to.line", placement: .leading),
          enabled: !model.isConfigBusy
        ) { model.play() },
        secondary: ready ? nil : LauncherSecondaryAction(title: "Other files") { setupStep = .chooseSource }
      ))
    }
    if case .single(_, let name) = game, Q1NativeSinglePlayer.title(of: name) == nil, !single.modFlavors.isEmpty {
      return (stage, LauncherActionBar(
        primary: .button("Add mod", icon: LauncherActionIcon("folder", placement: .leading)) { model.chooseMod() }
      ))
    }
    return (stage, LauncherActionBar(
      primary: .button("Add game files", icon: LauncherActionIcon("arrow.right", placement: .trailing)) {
        setupStep = .chooseSource
      }
    ))
  }

  private func singleSourceStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let single = model.single
    let game = model.singleGame
    let folderSelected = model.choice == .folder
    let next = model.singleImport
    let source: (kind: String, path: String)
    if case .single(let flavor, _) = next {
      source = (single.source(of: flavor), single.directory(of: flavor))
    } else {
      source = ("", "")
    }
    let found = next != nil && (source.kind == "folder") == folderSelected
    let cards: [LauncherSourceCard] = [
      LauncherSourceCard(id: "steam", title: "Steam", symbolName: "arrow.down.to.line", selected: !folderSelected) {
        model.selectSourceOnly(.depot)
      },
      LauncherSourceCard(id: "folder", title: "Folder", symbolName: "folder", selected: folderSelected) {
        model.selectSourceOnly(.folder)
      },
    ]

    let bodyText: String
    var bodyTone: LauncherTone = .muted
    if let problem = model.problem {
      bodyText = problem
      bodyTone = .danger
    } else if model.probingSingle && folderSelected {
      bodyText = "Checking these files."
    } else if found {
      bodyText = single.importSummary(of: game)
    } else if folderSelected {
      if model.singleProbe == nil {
        bodyText = "Choose the folder that contains id1. The launcher copies the files and leaves your originals in place."
      } else {
        bodyText = single.isKnown ? single.importSummary(of: game) : "This folder could not be checked. Choose another one."
        bodyTone = single.isDownloading || (model.singleReady && !single.importable.isEmpty) ? .muted : .danger
      }
    } else if single.isDownloading {
      bodyText = single.importSummary(of: game)
    } else {
      bodyText = "Download the full game with Steam for Mac. Sign in with an account that owns Quake."
    }

    let pill: LauncherInlinePill?
    if folderSelected {
      pill = found
        ? LauncherInlinePill(title: q1ShortPath(source.path), symbolName: "checkmark.circle", kind: .verified) { model.chooseFolder() }
        : LauncherInlinePill(
          title: model.singleProbe == nil && !model.probingSingle ? "Choose a folder..." : "Choose again...", symbolName: "folder", kind: .action
        ) { model.chooseFolder() }
    } else {
      pill = found ? LauncherInlinePill(title: q1ShortPath(source.path), symbolName: "checkmark.circle", kind: .verified) : nil
    }

    let stage = LauncherStageState(
      status: LauncherStageStatus(
        indicator: model.probingSingle && folderSelected ? .spinner : .dash, label: "Single player", tone: .accent, badge: "Step 1 of 3"
      ),
      header: .heading("Choose game files"),
      bodyText: bodyText,
      bodyTone: bodyTone,
      sourceCards: cards,
      inlinePill: pill
    )
    let primary: LauncherPrimaryAction
    if found {
      let ready = model.singleReady
      primary = .button(ready ? "Import" : "Import & Play", icon: LauncherActionIcon("arrow.down.to.line", placement: .leading)) {
        model.importSingle(thenPlay: !ready)
      }
    } else {
      primary = .button("Continue", icon: LauncherActionIcon("arrow.right", placement: .trailing), enabled: !folderSelected) {
        if model.steamApp == .running {
          model.startSteamDepotGuide()
        } else {
          setupStep = .steamAction
        }
      }
    }
    return (stage, LauncherActionBar(primary: primary, secondary: LauncherSecondaryAction(title: "Back") { resetSetup() }))
  }

  private func singleImportStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let progress = model.singleProgress
    let fraction = progress.map { min(max(Double($0.done) / Double($0.total), 0), 1) }
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dash, label: "Single player", tone: .accent),
      header: .heading("Importing", trailingMetric: fraction.map { "\(Int(($0 * 100).rounded()))%" }),
      bodyText: "Quake copies and checks your files. Your originals stay in place.",
      progress: LauncherProgressBlock(
        fraction: fraction,
        detail: progress.map { "\(q1FormatBytes($0.done)) of \(q1FormatBytes($0.total))" } ?? "Preparing game files..."
      )
    )
    return (stage, LauncherActionBar(
      primary: .busy("Importing..."),
      secondary: model.importingSingle ? LauncherSecondaryAction(title: "Cancel") { model.cancelSingleImport() } : nil
    ))
  }

  private var singleFileChecks: [LauncherFileCheckRow] {
    model.single.files(for: model.singleImport ?? model.singleGame).map { file in
      let (text, state): (String, StepState)
      switch file.state {
      case "ok": (text, state) = ("Verified", .done)
      case "missing": (text, state) = ("Waiting", .pending)
      case "growing", "truncated": (text, state) = ("Downloading", .current)
      default: (text, state) = ("Invalid", .failed)
      }
      return LauncherFileCheckRow(id: file.name, filename: file.name, statusText: text, state: state)
    }
  }

  private func readyStageAndActions() -> (LauncherStageState, LauncherActionBar) {
    let isShareware = model.readyOn == .free
    let headline = isShareware ? "Episode one and online QuakeWorld" : "QuakeWorld multiplayer with the full game"
    let chips: [LauncherSummaryChip] = [
      LauncherSummaryChip(id: "fps", symbolName: "display", text: fpsChipText),
      LauncherSummaryChip(id: "cfg", symbolName: "slider.horizontal.3", text: activeConfigLabel),
    ]
    let inlinePill: LauncherInlinePill? = isShareware
      ? LauncherInlinePill(title: "Use full game files", symbolName: "folder", kind: .action) {
        model.selectSourceOnly(model.steamInstallFound ? .steam : .depot)
        changingSource = true
        setupStep = .chooseSource
      }
      : nil
    let stage = LauncherStageState(
      status: LauncherStageStatus(indicator: .dot, label: "Ready to play", tone: .accent, badge: activeSourceBadge),
      header: .logo,
      headline: headline,
      bodyText: model.problem,
      bodyTone: .danger,
      summaryChips: chips,
      inlinePill: inlinePill,
      pinnedContent: modeSwitcher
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
        status: LauncherStageStatus(indicator: .dash, label: "Quake on Mac", tone: .accent),
        header: .logo,
        bodyText: model.problem ?? "Play Quake on Apple silicon. Use your full game files or start with the free first episode.",
        bodyTone: model.problem != nil ? .danger : .muted,
        footnoteText: "Independent fan project by \(profile.footerDomain)",
        pinnedContent: modeSwitcher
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
        id: "nquake",
        title: "nQuake",
        symbolName: "globe",
        selected: model.choice == .free
      ) {
        model.selectSourceOnly(.free)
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
          header: .heading("Quake found"),
          bodyText: model.problem ?? "An existing Steam installation was found in \(model.steamInstallSourceLabel). Copy the full game without changing the original files.",
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: model.steamInstallDisplayPath.map {
            LauncherInlinePill(title: q1ShortPath($0), symbolName: "folder", kind: .verified, action: nil)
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
          bodyText: model.problem ?? "Full game found in your Steam library. Quake will copy the game files into its own folder.",
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: model.depotDisplayPath.map {
            LauncherInlinePill(title: q1ShortPath($0), symbolName: "checkmark.circle", kind: .verified, action: nil)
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
        bodyText = "Download the full game with Steam for Mac. Sign in with an account that owns Quake."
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
        let stage = LauncherStageState(
          status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "Step 1 of 3"),
          header: .heading("Choose game files"),
          bodyText: model.problem ?? "Full game found. Quake will copy the game files into its own folder.",
          bodyTone: model.problem != nil ? .danger : .muted,
          sourceCards: cards,
          inlinePill: LauncherInlinePill(
            title: q1ShortPath(model.folderDisplayPath ?? "pak1.pak"),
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
          ? "No pak1.pak in this folder. Choose the full game's id1 folder or select pak1.pak directly."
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
          bodyText: model.problem ?? "Choose a Quake folder or pak1.pak. The launcher copies the files and leaves your originals in place.",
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
      bodyText: freeErr ?? "Play episode one and online QuakeWorld for free with nQuake shareware files.",
      bodyTone: freeErr != nil ? .danger : .muted,
      sourceCards: cards
    )
    let freeTitle = model.playsAtOnce ? "Play" : (model.freeReady ? "Play" : "Download & Play")
    let actions = LauncherActionBar(
      primary: .button(
        freeTitle,
        icon: LauncherActionIcon(freeTitle == "Play" ? "play" : "arrow.right", placement: freeTitle == "Play" ? .leading : .trailing)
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
        bodyText: model.problem ?? "Install Steam for Mac and sign in with the account that owns Quake. Return here to open the download guide.",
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
        bodyText: model.problem ?? "Start Steam and sign in. The launcher will open the console so you can download the original Quake files.",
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
        bodyText: model.problem ?? "Steam is ready. Open the Steam console to download the original Quake files.",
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
    let rows = model.isSingle ? singleFileChecks : snap.packRows
    let verified = model.isSingle ? model.singleImportArguments != nil : snap.allReady
    let downloading = model.isSingle ? rows.contains { $0.state == .current } : snap.presentPaks > 0 || snap.hasTempFiles
    let heading: String
    if verified {
      heading = "Files verified"
    } else if downloading {
      heading = "Waiting for Steam"
    } else {
      heading = "Run the command"
    }

    let bodyText: String
    let bodyTone: LauncherTone
    if let problem = model.problem {
      bodyText = problem
      bodyTone = .danger
    } else if verified {
      bodyText = model.isSingle
        ? "Your game files are verified. Quake is ready to import them."
        : "Both game files are verified. Quake is ready to import them."
      bodyTone = .muted
    } else if downloading {
      bodyText = model.isSingle
        ? "Leave Steam open. Quake will prepare the game once these files finish downloading."
        : "Leave Steam open. Quake will prepare the game once both files finish downloading."
      bodyTone = .muted
    } else {
      bodyText = "Copy this command, click the Steam console, then press \u{2318}V and Return."
      bodyTone = .muted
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
      commandBox: LauncherCommandBox(command: Q1NativeArt.depotCommand, copied: model.copiedFeedback) {
        model.copyDepotCommand()
      },
      fileChecks: rows,
      inlinePill: inlinePill
    )

    let primary: LauncherPrimaryAction
    if model.problem != nil && verified {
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

  private func busyStageAndActions(forceBadge: String? = nil) -> (LauncherStageState, LauncherActionBar) {
    let isFreeDownload = model.busyState == "use-free" || model.playing == .free
    let progress = model.importProgress
    let fraction: Double?
    let percentText: String?
    let detail: String?
    if let progress, progress.total > 0 {
      let clamped = min(max(Double(progress.done) / Double(progress.total), 0), 1)
      fraction = clamped
      percentText = "\(Int((clamped * 100).rounded()))%"
      detail = "\(q1FormatBytes(progress.done)) of \(q1FormatBytes(progress.total))"
    } else {
      fraction = nil
      percentText = nil
      detail = isFreeDownload ? "Preparing nQuake shareware files..." : "Preparing game files..."
    }

    if isFreeDownload {
      let stage = LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", tone: .accent, badge: "nQuake"),
        header: .heading("Downloading nQuake", trailingMetric: percentText),
        bodyText: "Downloading episode one and online QuakeWorld files.",
        progress: LauncherProgressBlock(fraction: fraction, detail: detail)
      )
      return (stage, LauncherActionBar(primary: .busy("Downloading...")))
    }

    let badge = forceBadge ?? (model.playing == .folder || model.choice == .folder ? "Folder" : "Steam")
    let steps: [LauncherProgressStep] = [
      LauncherProgressStep(id: "verify", title: "Check pak0.pak and pak1.pak", state: .done),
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
              subtitle: "QuakeWorld only.",
              error: model.prefsProblem,
              kind: .menu(
                options: Q1NativeFrameCap.allCases.map {
                  LauncherMenuOption(id: $0.rawValue, label: $0.label)
                },
                selectionID: model.frameCap.rawValue,
                enabled: controlsEnabled,
                onSelect: { raw in
                  if let cap = Q1NativeFrameCap(rawValue: raw) {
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
              subtitle: "Hold Option when opening Quake to show the launcher.",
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
        detectedTitle = label.localizedCaseInsensitiveContains("nquake") ? "nQuake config found" : "\(label) found"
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

    let configTab = LauncherSettingsTab(
      id: "config",
      title: "Config",
      symbolName: "doc.text",
      minimumButtonWidth: 115,
      sections: [
        LauncherSettingsSection(id: "config-files", title: "Config files", rows: configRows),
        LauncherSettingsSection(
          id: "quakeworld",
          title: "QuakeWorld",
          rows: [
            LauncherSettingsRow(
              id: "pro-defaults",
              title: "Pro Defaults",
              subtitle: "FOV 110, bright green enemy model and standard online netcode settings.",
              kind: .action(
                labels: LauncherActionLabels(idle: "Apply", busy: "Applying...", applied: "Applied"),
                phase: proDefaultsPhase,
                onTap: { model.applyProDefaults() }
              )
            ),
          ]
        ),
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
          title: "QuakeWorld",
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
              title: "Quake data",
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
          id: "single-player",
          title: "Single player",
          rows: [
            LauncherSettingsRow(
              id: "single-files",
              title: "Campaigns",
              subtitle: "Import from Steam or a folder.",
              kind: .action(
                labels: LauncherActionLabels(idle: "Add files..."),
                phase: controlsEnabled ? .idle : .disabled,
                onTap: {
                  _ = navigation.closeDrawer()
                  model.chooseSinglePlayer()
                  setupStep = .chooseSource
                }
              )
            ),
            LauncherSettingsRow(
              id: "single-mods",
              title: "Mods",
              subtitle: model.single.modFlavors.isEmpty
                ? "Import Quake first."
                : "Add an unpacked mod folder. Add-ons you download in the game appear in the campaign list.",
              kind: .action(
                labels: LauncherActionLabels(idle: "Add mod..."),
                phase: controlsEnabled && !model.single.modFlavors.isEmpty ? .idle : .disabled,
                onTap: {
                  _ = navigation.closeDrawer()
                  model.chooseSinglePlayer()
                  resetSetup()
                  model.chooseMod()
                }
              )
            ),
          ]
        ),
        LauncherSettingsSection(
          id: "engine",
          title: Q1NativeBundleMetadata.engineVersions.count > 1 ? "Engines" : "Engine",
          rows: Q1NativeBundleMetadata.engineVersions.map {
            LauncherSettingsRow(id: $0, title: $0, kind: .value(symbolName: "cpu", tone: .accent))
          }
        ),
      ]
    )

    let versionTitle = Q1NativeBundleMetadata.installedAppVersion.map { "Quake \($0)" } ?? "Quake"
    var updateRows: [LauncherSettingsRow] = [
      LauncherSettingsRow(
        id: "current-version",
        title: versionTitle,
        kind: .action(
          labels: LauncherActionLabels(idle: "Check now", busy: "Checking...", disabled: "Unavailable"),
          phase: Q1NativeUpdates.hasFeed ? (updateState.checking ? .busy : .idle) : .disabled,
          onTap: {
            _ = navigation.closeDrawer()
            Q1NativeUpdates.checkNow()
          }
        )
      ),
    ]
    if let available = offeredVersion {
      updateRows.append(
        LauncherSettingsRow(
          id: "available-update",
          title: "Quake \(available) available",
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
              subtitle: "QuakeWorld only.",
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

private func q1FormatBytes(_ bytes: Int64) -> String {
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

private func q1ShortPath(_ raw: String) -> String {
  let parts = raw.split(separator: "/").map(String.init)
  guard parts.count > 3 else { return raw }
  return parts.suffix(3).joined(separator: "/")
}
