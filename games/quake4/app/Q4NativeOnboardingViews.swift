import AppKit
import SwiftUI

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

@MainActor
struct Q4NativeOnboardingWindow: View {
  @ObservedObject var model: Q4NativeOnboardingModel
  @StateObject private var navigation: LauncherNavigationState
  @State private var choosing: Bool
  @State private var transientNotice: LauncherNotice?
  @State private var noticeTask: Task<Void, Never>?
  @ObservedObject private var updates = LauncherUpdates.state
  private let previewReleases: LauncherReleasesModel?
  private var releases: LauncherReleasesModel {
    previewReleases ?? .github(profile: .q4, offeredVersion: updates.discoveredVersion)
  }

  init(model: Q4NativeOnboardingModel, navigation: LauncherNavigationState? = nil,
       choosing: Bool = false, releases: LauncherReleasesModel? = nil) {
    self.model = model
    _navigation = StateObject(wrappedValue: navigation ?? LauncherNavigationState())
    _choosing = State(initialValue: choosing)
    previewReleases = releases
  }

  private var showUpdateOffer: Bool {
    LauncherUpdates.hasFeed && !updates.offerDismissed && (updates.discoveredVersion != nil || updates.checking)
  }

  private var busy: Bool {
    model.fetching || model.playing != nil || model.checkingFolder || model.configAction != nil || model.mapAction != nil
  }
  private var source: String? {
    switch model.readyOn {
    case .depot: "Steam"
    case .steam: model.bottleSourceLabel
    case .folder: "Folder"
    case nil: nil
    }
  }

  private var config: String {
    if model.importedConfigFrom != nil { return "Imported config" }
    if model.starterConfigApplied { return "Starter Config" }
    return model.homeConfigPresent ? "Local config" : "Default config"
  }

  private func showSavedNotice(_ message: String) {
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

  var body: some View {
    let (stage, actions) = screen
    LauncherShellView(
      profile: .q4,
      snapshot: LauncherSnapshot(
        stage: stage, actions: actions, settings: settings, legal: Self.legal, releases: releases,
        notice: transientNotice, onOpenURL: { _ = model.openURL($0) }
      ),
      navigation: navigation
    )
    .background(
      Q4NativeWindowLevel(floating: model.phase == .depotGuide)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    )
    .onChange(of: model.readyOn) { _, source in
      if source != nil { choosing = false }
    }
    .onChange(of: model.autoCloned) { _, cloned in
      if cloned { choosing = false }
    }
    .onDisappear {
      noticeTask?.cancel()
      noticeTask = nil
    }
  }

  private typealias Screen = (LauncherStageState, LauncherActionBar)

  private var screen: Screen {
    if !model.hasScript || !model.loaded {
      let stage = LauncherStageState(
        status: .init(indicator: model.hasScript ? .spinner : .dash, label: "Quake 4"),
        header: .logo, bodyText: model.problem ?? "Checking this Mac…",
        bodyTone: model.problem == nil ? .muted : .danger
      )
      return (stage, .init(primary: model.hasScript ? .busy("Checking…") : .button("Quit") { NSApp.terminate(nil) }))
    }
    if let action = model.mapAction {
      let label = action == .installingPack ? "Downloading maps" : "Importing maps"
      return (.init(status: .init(indicator: .spinner, label: "Quake 4"), header: .heading(label)),
              .init(primary: .busy("\(label)…")))
    }
    if model.checkingFolder || model.configAction != nil {
      let label = model.checkingFolder
        ? "Checking folder"
        : model.configAction == .applyingStarter ? "Applying Starter Config" : "Importing config"
      return (.init(status: .init(indicator: .spinner, label: "Quake 4"), header: .heading(label)),
              .init(primary: .busy("\(label)…")))
    }
    if busy {
      let fraction = model.importProgress.map { Double($0.done) / Double($0.total) }
      let stage = LauncherStageState(
        status: .init(indicator: .spinner, label: "Game files"),
        header: .heading("Importing", trailingMetric: fraction.map { "\(Int($0 * 100))%" }),
        progress: .init(fraction: fraction, detail: "Preparing Quake 4 files…")
      )
      return (stage, .init(primary: .busy("Importing…")))
    }
    if model.phase == .depotGuide { return guide }
    if showUpdateOffer || previewReleases?.offeredVersion != nil {
      let version = releases.offeredVersion
      let stage = LauncherStageState(
        status: .init(indicator: .dash, label: "Launcher update", badge: version),
        header: .heading("Update available"),
        bodyText: "Quake 4 will restart to finish the update.",
        inlinePill: .init(title: "Patch notes", symbolName: "doc.text", kind: .patchNotes)
      )
      return (stage, .init(primary: .button("Update now", icon: .init("arrow.right", placement: .trailing), enabled: !updates.checking) {
        LauncherUpdates.dismissOffer()
        LauncherUpdates.checkNow()
      }, secondary: .init(title: "Later") { LauncherUpdates.dismissOffer() }))
    }
    if choosing { return sources }
    if let active = model.readyOn {
      let cap = model.frameCap
      let fps = cap == .config ? "Config FPS" : cap == .uncapped ? cap.label : "\(cap.label) FPS"
      let stage = LauncherStageState(
        status: .init(label: "Ready to play", badge: source), header: .logo,
        headline: model.dataHasLangPak ? "Full game" : "Core game files",
        bodyText: model.problem ?? (model.dataHasLangPak ? nil : "Language pack missing"),
        bodyTone: model.problem == nil ? .warning : .danger,
        summaryChips: [
          .init(id: "fps", symbolName: "display", text: fps),
          .init(id: "config", symbolName: "slider.horizontal.3", text: config),
        ]
      )
      return (stage, .init(primary: .button("Play", icon: .init("play")) {
        model.select(active)
        model.play()
      }))
    }
    let stage = LauncherStageState(
      status: .init(indicator: .dash, label: "Quake 4 on Mac"), header: .logo,
      bodyText: "Play Quake 4 on Apple silicon. Use your Steam copy or an existing game folder.",
      footnoteText: "Independent fan project by quake.onmac.io"
    )
    return (stage, .init(primary: .button("Get started", icon: .init("arrow.right", placement: .trailing)) {
      choosing = true
    }))
  }

  private var sources: Screen {
    let folder = model.choice == .folder
    var cards = [LauncherSourceCard(id: "depot", title: "Steam", symbolName: "arrow.down.to.line",
                                    selected: model.choice == .depot) { model.select(.depot) }]
    if model.bottleFound || model.readyOn == .steam {
      cards.append(.init(id: "steam", title: "Existing", symbolName: "internaldrive",
                         selected: model.choice == .steam) { model.select(.steam) })
    }
    cards.append(.init(id: "folder", title: "Folder", symbolName: "folder", selected: folder) {
      model.select(.folder)
    })
    let back = LauncherSecondaryAction(title: "Back") {
      if let active = model.readyOn { model.select(active) }
      model.problem = nil
      choosing = false
    }
    let detail: String
    let primary: LauncherPrimaryAction
    var pill: LauncherInlinePill?
    if model.canPlaySelected {
      switch model.choice {
      case .folder: detail = model.folderDisplayPath ?? "Quake 4 folder verified."
      case .steam: detail = "Quake 4 found in \(model.bottleSourceLabel)."
      case .depot: detail = "Quake 4 found in your Steam library."
      }
      primary = .button(model.playsAtOnce ? "Play" : "Import & Play", icon: .init("play")) { model.play() }
      if folder {
        pill = .init(title: "Choose another folder", symbolName: "folder") { model.chooseFolder() }
      }
    } else if folder {
      detail = model.folderMessage.isEmpty ? "Choose your Quake 4 folder, q4base folder or pak001.pk4." : model.folderMessage
      primary = .button("Choose folder", icon: .init("folder")) { model.chooseFolder() }
    } else if model.choice == .steam {
      detail = "The existing installation is no longer available."
      primary = .button("Use Steam") { model.select(.depot) }
    } else {
      switch model.steamApp {
      case .absent:
        detail = "Install Steam for Mac and sign in with the account that owns Quake 4."
        primary = .button("Get Steam", icon: .init("arrow.up.right")) { model.openGetSteam() }
      case .stopped:
        detail = "Start Steam and sign in to download Quake 4."
        primary = model.openingSteam ? .busy("Starting Steam…") : .button("Open Steam") { model.triggerOpenSteam() }
      case .running:
        detail = "Use the Steam console to download the game files and English language pack."
        primary = .button("Download via Steam", icon: .init("arrow.down.to.line")) { model.startSteamDepotGuide() }
      }
      if model.steamApp != .running {
        pill = .init(title: "Open download guide", symbolName: "book") { model.startSteamDepotGuide() }
      }
    }
    let stage = LauncherStageState(
      status: .init(indicator: .dash, label: "Setup"), header: .heading("Choose game files"),
      bodyText: model.problem ?? detail,
      bodyTone: model.problem != nil || (folder && model.folderState == "missing") ? .danger : .muted,
      sourceCards: cards, inlinePill: pill
    )
    return (stage, .init(primary: primary, secondary: back))
  }

  private var guide: Screen {
    let snap = model.depotSnapshot
    let target: Q4NativeOnboardingModel.CopyTarget = snap.coreReady ? .lang : .core
    let command = target == .core ? Q4NativeArt.depotCoreCommand : Q4NativeArt.depotLangCommand
    let failed = snap.checks.contains { $0.state == .failed }
    let detail = failed ? "Run the command again to replace the damaged files." :
      "Paste the command into the Steam console and press Return. Leave Steam open."
    let stage = LauncherStageState(
      status: .init(indicator: .dash, label: "Steam download", badge: snap.coreReady ? "Step 2 of 2" : "Step 1 of 2"),
      header: .heading(snap.coreReady ? "Language pack" : "Game files"),
      bodyText: model.problem ?? detail, bodyTone: failed || model.problem != nil ? .danger : .muted,
      commandBox: .init(command: command, copied: model.copiedTarget == target) { model.copyCommand(target) },
      fileChecks: snap.checks,
      inlinePill: snap.coreReady && !snap.langReady && snap.coreOnlyStableSeconds >= 10
        ? .init(title: "Import without language pack") { model.importDepotAvailable() } : nil
    )
    let primary: LauncherPrimaryAction
    if snap.allReady {
      primary = .button("Retry import", icon: .init("arrow.clockwise")) { model.importDepotAvailable() }
    } else if model.steamApp == .absent {
      primary = .button("Get Steam") { model.openGetSteam() }
    } else if model.steamApp == .stopped {
      primary = .button("Open Steam", enabled: !model.openingSteam) { model.triggerOpenSteam() }
    } else {
      primary = .button("Open Steam Console", icon: .init("arrow.up.right.square")) { model.reopenSteamConsole() }
    }
    return (stage, .init(primary: primary, secondary: .init(title: "Back") { model.cancelDepotGuide() }))
  }

  private var settings: LauncherSettingsModel {
    let enabled = model.loaded && !showUpdateOffer && !busy && model.phase == .choices
    let phase: LauncherRowActionPhase = enabled ? .idle : .disabled
    let graphics = LauncherSettingsTab(id: "graphics", title: "Graphics", symbolName: "display", sections: [
      .init(id: "display", title: "Display", rows: [
        .init(id: "fps", title: "FPS cap", error: model.prefsProblem, kind: .menu(
          options: Q4NativeFrameCap.allCases.map { .init(id: $0.rawValue, label: $0.label) },
          selectionID: model.frameCap.rawValue, enabled: enabled
        ) { raw in
          if let cap = Q4NativeFrameCap(rawValue: raw) { model.setFrameCap(cap) }
        }),
        .init(id: "hud", title: "Performance HUD",
              kind: .toggle(isOn: model.metalHUD, enabled: enabled, onChange: model.setMetalHUD)),
      ]),
      .init(id: "launcher", title: "Launcher", rows: [
        .init(id: "skip", title: "Skip launcher on startup",
              subtitle: "Hold Option when opening Quake 4 to show the launcher.",
              kind: .toggle(isOn: model.skipLauncher, enabled: enabled, onChange: model.setSkipLauncher)),
      ]),
    ])
    var rows: [LauncherSettingsRow] = [
      .init(id: "local", title: config, error: model.configProblem,
            kind: .action(labels: .init(idle: "Open Folder"), phase: model.homeConfigDir == nil ? .disabled : phase,
                          onTap: model.openConfigFolder)),
      .init(id: "starter-config", title: "Starter Config",
            subtitle: "105 FOV, 240 FPS, bright enemies and shown gun. Backs up existing settings first.",
            kind: .action(labels: .init(idle: "Apply", busy: "Applying…"),
                          phase: model.configAction == .applyingStarter ? .busy : phase) {
        model.applyStarterConfig { ok in
          if ok { showSavedNotice("Starter Config applied") }
        }
      }),
      .init(id: "choose", title: "Import a config file",
            kind: .action(labels: .init(idle: "Choose…", busy: "Importing…"),
                          phase: model.configAction == .importing ? .busy : phase, onTap: model.chooseConfigFile)),
    ]
    if model.detectedConfigDir != nil {
      rows.append(.init(id: "detected", title: model.detectedConfigLabel ?? "Detected config",
                        subtitle: "\(model.detectedConfigCount) config files found",
                        kind: .action(labels: .init(idle: "Import", busy: "Importing…"),
                                      phase: model.configAction == .importing ? .busy : phase) { model.importDetectedConfig() }))
    }
    let configuration = LauncherSettingsTab(id: "config", title: "Config", symbolName: "slider.horizontal.3",
      sections: [.init(id: "config", title: "Configuration", rows: rows)])
    let game = LauncherSettingsTab(id: "game", title: "Game", symbolName: "gamecontroller", sections: [
      .init(id: "files", title: "Game files", rows: [
        .init(id: "source", title: model.inUseLabel ?? source ?? "Not installed",
              kind: .action(labels: .init(idle: "Change…"), phase: phase) {
          navigation.closeDrawer()
          choosing = true
        }),
        .init(id: "data", title: "Quake 4 data",
              kind: .action(labels: .init(idle: "Open Folder"), phase: model.resolvedBasePath == nil ? .disabled : phase) {
          if let path = model.resolvedBasePath { _ = model.revealFolder(URL(fileURLWithPath: path)) }
        }),
      ]),
      .init(id: "maps", title: "Maps", rows: [
        .init(id: "map-pack", title: "Competitive 1v1 Map Pack",
              subtitle: "Aerowalk, Galang, L4DM4, Monsoon, Phrantic, Placebo Effect and Torment. 22 MB download.",
              error: model.mapPackProblem,
              kind: .action(labels: .init(idle: "Download", busy: "Downloading…", applied: "Installed"),
                            phase: model.mapAction == .installingPack ? .busy : model.mapPackInstalled ? .applied : phase) {
          model.installMapPack { ok in
            if ok { showSavedNotice("Map pack installed") }
          }
        }),
        .init(id: "import-maps", title: "Import custom maps",
              subtitle: "Choose a .pk4 map file or a folder of maps.",
              error: model.mapImportProblem,
              kind: .action(labels: .init(idle: "Choose…", busy: "Importing…"),
                            phase: model.mapAction == .importing ? .busy : phase) {
          model.chooseMaps { ok in
            if ok { showSavedNotice("Maps imported") }
          }
        }),
      ]),
      .init(id: "engine", title: "Engine", rows: [
        .init(id: "version", title: "openQ4 · \(model.openQ4Commit)",
              kind: .action(labels: .init(idle: "Open Source"), phase: model.bundledSourceDir == nil ? .disabled : phase,
                            onTap: model.openBundledSourceFolder)),
      ]),
    ])
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let updates = LauncherSettingsTab(id: "updates", title: "Updates", symbolName: "arrow.triangle.2.circlepath", sections: [
      .init(id: "updates", title: "Updates", rows: [
        .init(id: "check", title: version.map { "Quake 4 \($0)" } ?? "Quake 4",
              kind: .action(labels: .init(idle: "Check now", busy: "Checking…", disabled: "Unavailable"),
                            phase: updates.checking ? .busy : LauncherUpdates.hasFeed && !busy ? .idle : .disabled, onTap: LauncherUpdates.checkNow)),
        .init(id: "notes", title: "Patch notes", kind: .action(labels: .init(idle: "View")) {
          navigation.openDrawer(.patchNotes)
        }),
      ]),
    ])
    let recovery = LauncherSettingsTab(id: "recovery", title: "Recovery", symbolName: "wrench.and.screwdriver", sections: [
      .init(id: "logs", title: "Diagnostics", rows: [
        .init(id: "debug", title: "Debug logging", error: model.prefsProblem,
              kind: .toggle(isOn: model.debugLogging, enabled: enabled, onChange: model.setDebugLogging)),
        .init(id: "collect", title: "Collect logs",
              kind: .action(labels: .init(idle: "Collect", busy: "Collecting…"),
                            phase: model.collectingLogs ? .busy : phase) { model.collectLogs() }),
      ]),
    ])
    return .init(sourceBadge: source, tabs: [graphics, configuration, game, updates, recovery])
  }

  private static let legal: LauncherLegalModel = {
    let files = [
      ("launcher-kit-MIT.txt", "Launcher kit", "MIT"),
      ("applauncher-LGPL-2.1.txt", "App launcher", "LGPL 2.1"),
      ("LICENSE", "openQ4", "GPL 3"),
      ("LICENSING.md", "openQ4 licensing", "License overview"),
      ("DOOM-3-ADDITIONAL-TERMS.txt", "DOOM 3", "Additional terms"),
      ("DOOM-3-BFG-ADDITIONAL-TERMS.txt", "DOOM 3 BFG", "Additional terms"),
      ("QUAKE-4-SDK-EULA.rtf", "Quake 4 SDK", "End user license agreement"),
      ("BarlowCondensed-OFL.txt", "Barlow Condensed", "Open Font License"),
      ("Sparkle-LICENSE.txt", "Sparkle", "License"),
      ("SDL3-zlib.txt", "SDL3", "zlib"),
      ("openal-soft/COPYING", "OpenAL Soft", "LGPL 2"),
      ("openal-soft/LICENSE-pffft", "PFFFT", "License"),
      ("openal-soft/LICENSE-fmt", "fmt", "License"),
      ("openal-soft/LICENSE-gsl", "GSL", "License"),
      ("RmlUi.txt", "RmlUi", "License"),
      ("JsonCpp.txt", "JsonCpp", "License"),
      ("libtess2.txt", "libtess2", "License"),
      ("zlib-ng.txt", "zlib-ng", "License"),
      ("stb_vorbis.txt", "stb_vorbis", "License"),
      ("MD4.txt", "MD4", "License"),
      ("KHRONOS-GLES-MIT.txt", "Khronos", "MIT"),
    ]
    let dirs = LauncherLicenseLoader.defaultDirectories()
    let notices = files.compactMap { file, title, subtitle -> LauncherLicenseNotice? in
      guard let url = dirs.map({ $0.appendingPathComponent(file) }).first(where: {
        FileManager.default.fileExists(atPath: $0.path)
      }) else { return nil }
      if url.pathExtension == "rtf" {
        guard let data = try? Data(contentsOf: url),
              let text = NSAttributedString(rtf: data, documentAttributes: nil)?.string else { return nil }
        return .init(id: file, title: title, subtitle: subtitle, body: text)
      }
      return LauncherLicenseLoader.loadNotices(specs: [
        .init(id: file, title: title, subtitle: subtitle, filenames: [file]),
      ], directories: dirs).first
    }
    return LauncherLegalModel(sectionTitle: "Quake on Mac", notices: notices)
  }()
}
