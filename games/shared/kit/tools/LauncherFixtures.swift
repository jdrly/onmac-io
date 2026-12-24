import SwiftUI

enum LauncherFixtureScreen: String, CaseIterable, Identifiable, Sendable {
  case welcome = "welcome"
  case steamSetup = "steam-setup"
  case folderChoose = "folder-choose"
  case folderVerified = "folder-verified"
  case folderMissing = "folder-missing"
  case steamConsole = "steam-console"
  case downloading = "downloading-wrapped"
  case importing = "importing"
  case ready = "ready"
  case sharewareReady = "shareware-ready"
  case playing = "playing"
  case updateAvailable = "update-available"
  case fpsMenu = "fps-menu"
  case settingsGraphics = "settings-graphics"
  case settingsConfig = "settings-config"
  case settingsGame = "settings-game"
  case settingsUpdates = "settings-updates"
  case settingsRecovery = "settings-recovery"
  case settingsSavedNotice = "settings-saved-notice"
  case configErrorModal = "config-error-modal"
  case repairConfirmModal = "repair-confirm-modal"
  case installLogModal = "install-log-modal"
  case social = "social"
  case legal = "legal"
  case licenseReader = "license-reader"
  case patchNotes = "patch-notes"
  case patchNotesEmpty = "patch-notes-empty"
  case patchNotesError = "patch-notes-error"
  case director = "director"

  var id: String { rawValue }

  var shortTitle: String {
    switch self {
    case .welcome: return "Welcome"
    case .steamSetup: return "Game files"
    case .folderChoose: return "Folder"
    case .folderVerified: return "Verified"
    case .folderMissing: return "Missing file"
    case .steamConsole: return "Console"
    case .downloading: return "Downloading"
    case .importing: return "Installing"
    case .ready: return "Ready"
    case .sharewareReady: return "Shareware"
    case .playing: return "Playing"
    case .updateAvailable: return "Update"
    case .fpsMenu: return "FPS cap"
    case .settingsGraphics: return "Graphics"
    case .settingsConfig: return "Config"
    case .settingsGame: return "Game"
    case .settingsUpdates: return "Updates"
    case .settingsRecovery: return "Recovery"
    case .settingsSavedNotice: return "Saved"
    case .configErrorModal: return "Config error"
    case .repairConfirmModal: return "Repair?"
    case .installLogModal: return "Install log"
    case .social: return "Social"
    case .legal: return "Legal"
    case .licenseReader: return "License"
    case .patchNotes: return "Patch notes"
    case .patchNotesEmpty: return "Empty notes"
    case .patchNotesError: return "Notes error"
    case .director: return "Director"
    }
  }
}

@MainActor
enum LauncherFixtures {
  static func navigation(for screen: LauncherFixtureScreen) -> LauncherNavigationState {
    switch screen {
    case .fpsMenu:
      let navigation = LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "graphics")
      navigation.settingsMenuID = "fps-cap"
      return navigation
    case .settingsGraphics, .settingsSavedNotice:
      return LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "graphics")
    case .settingsConfig, .configErrorModal:
      return LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "config")
    case .settingsGame:
      return LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "game")
    case .settingsUpdates:
      return LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "updates")
    case .settingsRecovery, .repairConfirmModal:
      return LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "recovery")
    case .social:
      return LauncherNavigationState(activeDrawer: .social)
    case .legal:
      return LauncherNavigationState(activeDrawer: .legal)
    case .licenseReader:
      return LauncherNavigationState(activeDrawer: .legal, selectedLicenseID: "gpl2")
    case .patchNotes, .patchNotesEmpty, .patchNotesError:
      return LauncherNavigationState(activeDrawer: .patchNotes)
    case .director:
      return LauncherNavigationState(showDirector: true)
    default:
      return LauncherNavigationState()
    }
  }

  static func snapshot(
    profile: LauncherProfile = .q1,
    screen: LauncherFixtureScreen
  ) -> LauncherSnapshot {
    let settings = sampleSettings(
      profile: profile,
      fpsSelection: screen == .settingsSavedNotice ? "231" : "308",
      hudOn: screen == .settingsSavedNotice,
      skipOn: screen == .settingsSavedNotice
    )
    let legal = LauncherLegalModel(sectionTitle: "Quake on Mac", notices: sampleNotices(for: profile))
    let releases = sampleReleasesModel(profile: profile, screen: screen)
    let notice: LauncherNotice? = screen == .settingsSavedNotice
      ? LauncherNotice(id: "saved", message: "Settings saved", symbolName: "checkmark.circle", tone: .accent)
      : nil
    let modal = sampleModal(for: screen)

    return LauncherSnapshot(
      stage: stageState(profile: profile, screen: screen),
      actions: actionBar(screen: screen),
      settings: settings,
      legal: legal,
      releases: releases,
      modal: modal,
      notice: notice,
      onOpenURL: { _ in }
    )
  }

  static func directorConfig(
    selected: LauncherFixtureScreen,
    onSelect: @escaping @MainActor (LauncherFixtureScreen) -> Void
  ) -> LauncherDirectorConfig {
    let featured: [LauncherFixtureScreen] = [
      .welcome, .steamSetup, .folderChoose, .folderVerified, .folderMissing, .steamConsole, .importing,
      .ready, .sharewareReady, .playing, .updateAvailable, .patchNotes, .social, .legal,
      .settingsGraphics, .settingsConfig, .settingsGame, .settingsUpdates, .settingsRecovery, .settingsSavedNotice, .configErrorModal,
    ]
    return LauncherDirectorConfig(
      presets: featured.map { item in
        LauncherDirectorPreset(
          id: item.id,
          title: item.shortTitle,
          selected: item == selected,
          select: { onSelect(item) }
        )
      },
      quickActions: [
        LauncherDirectorQuickAction(
          id: "quick-settings",
          title: "Settings",
          active: selected == .settingsGraphics,
          trigger: { onSelect(.settingsGraphics) }
        ),
        LauncherDirectorQuickAction(
          id: "quick-update",
          title: "Update",
          active: selected == .updateAvailable,
          trigger: { onSelect(.updateAvailable) }
        ),
      ]
    )
  }

  static func makeRenderView(
    profile: LauncherProfile = .q1,
    screen: LauncherFixtureScreen,
    includeDirector: Bool = false
  ) -> AnyView {
    let nav = navigation(for: screen)
    let snap = snapshot(profile: profile, screen: screen)
    let director = (includeDirector || screen == .director)
      ? directorConfig(selected: screen == .director ? .ready : screen, onSelect: { _ in })
      : nil
    return AnyView(
      LauncherShellView(
        profile: profile,
        snapshot: snap,
        navigation: nav,
        director: director
      )
      .frame(width: LauncherShellMetrics.referenceWidth, height: LauncherShellMetrics.referenceHeight)
    )
  }

  static func renderCatalog(for profile: LauncherProfile = .q1) -> [(name: String, view: AnyView)] {
    let screens: [LauncherFixtureScreen] = [
      .welcome,
      .steamSetup,
      .folderChoose,
      .folderVerified,
      .folderMissing,
      .steamConsole,
      .importing,
      .downloading,
      .ready,
      .playing,
      .updateAvailable,
      .settingsGraphics,
      .fpsMenu,
      .settingsConfig,
      .settingsGame,
      .settingsUpdates,
      .settingsRecovery,
      .settingsSavedNotice,
      .configErrorModal,
      .repairConfirmModal,
      .installLogModal,
      .social,
      .legal,
      .licenseReader,
      .patchNotes,
      .patchNotesError,
      .director,
    ]
    return screens.map { screen in
      (
        name: "shell-\(profile.key)-\(screen.rawValue)",
        view: makeRenderView(profile: profile, screen: screen, includeDirector: screen == .director)
      )
    }
  }

  private static func stageState(
    profile: LauncherProfile,
    screen: LauncherFixtureScreen
  ) -> LauncherStageState {
    switch screen {
    case .welcome:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Quake on Mac"),
        header: .logo,
        bodyText: "Play \(profile.displayName) on Apple silicon. Use your full game files or start with the free first episode.",
        footnoteText: "Independent fan project by \(profile.footerDomain)",
        pinnedContent: AnyView(LauncherSegmentedControl(
          label: "Game mode",
          options: [.init(id: "solo", label: "Single Player"), .init(id: "online", label: "Multiplayer")],
          selection: "solo"
        ) { _ in })
      )

    case .steamSetup:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", badge: "Step 1 of 3"),
        header: .heading("Choose game files"),
        bodyText: "Download the full game with Steam for Mac. Sign in with an account that owns \(profile.displayName).",
        sourceCards: sourceCards(selectedID: "steam")
      )

    case .folderChoose:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", badge: "Step 1 of 3"),
        header: .heading("Choose game files"),
        bodyText: "Choose a \(profile.displayName) folder or pak1.pak. The launcher copies the files and leaves your originals in place.",
        sourceCards: sourceCards(selectedID: "folder"),
        inlinePill: LauncherInlinePill(title: "Choose a folder or file...", symbolName: "folder", action: {})
      )

    case .folderVerified:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", badge: "Step 1 of 3"),
        header: .heading("Choose game files"),
        bodyText: "Full game found. \(profile.displayName) will copy the game files into its own folder.",
        sourceCards: sourceCards(selectedID: "folder"),
        inlinePill: LauncherInlinePill(title: "Quake/id1/pak1.pak", symbolName: "checkmark.circle", kind: .verified, action: nil)
      )

    case .folderMissing:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", badge: "Step 1 of 3"),
        header: .heading("Choose game files"),
        bodyText: "No pak1.pak in this folder. Choose the full game's id1 folder or select pak1.pak directly.",
        bodyTone: .danger,
        sourceCards: sourceCards(selectedID: "folder"),
        inlinePill: LauncherInlinePill(title: "Choose again...", symbolName: "folder", action: {})
      )

    case .steamConsole:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Steam download", badge: "Step 3 of 3"),
        header: .heading("Run the command"),
        bodyText: "Copy this command, click the Steam console, then press \u{2318}V and Return.",
        commandBox: LauncherCommandBox(command: "download_depot 2310 2311", copied: false, copy: {}),
        fileChecks: [
          LauncherFileCheckRow(id: "pak0", filename: "pak0.pak", statusText: "Waiting", state: .pending),
          LauncherFileCheckRow(id: "pak1", filename: "pak1.pak", statusText: "Waiting", state: .pending),
        ]
      )

    case .downloading:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Shareware", badge: "nQuake"),
        header: .heading("Downloading\nnQuake", trailingMetric: "86%"),
        bodyText: "Keep Quake open while the game files download.",
        progress: LauncherProgressBlock(
          fraction: 0.86,
          steps: [
            LauncherProgressStep(id: "prepare", title: "Prepare the game folder", state: .done),
            LauncherProgressStep(id: "download", title: "Download nQuake", state: .current),
            LauncherProgressStep(id: "verify", title: "Verify shareware files", state: .pending),
            LauncherProgressStep(id: "engine", title: "Prepare QuakeWorld", state: .pending),
          ]
        )
      )

    case .importing, .installLogModal:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Setup", badge: "Steam"),
        header: .heading("Importing", trailingMetric: "68%"),
        progress: LauncherProgressBlock(
          fraction: 0.68,
          steps: [
            LauncherProgressStep(id: "verify", title: "Check pak0.pak and pak1.pak", state: .done),
            LauncherProgressStep(id: "copy", title: "Copy game files", state: .done),
            LauncherProgressStep(id: "engine", title: "Prepare ezQuake", state: .current),
            LauncherProgressStep(id: "save", title: "Save file source", state: .pending),
          ]
        )
      )

    case .sharewareReady:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dot, label: "Ready to play", badge: "Shareware"),
        header: .logo,
        headline: "Episode One and QuakeWorld",
        summaryChips: [
          LauncherSummaryChip(id: "fps", symbolName: "display", text: "308 FPS"),
          LauncherSummaryChip(id: "cfg", symbolName: "slider.horizontal.3", text: "Default config"),
        ]
      )

    case .playing:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dot, label: "Playing", badge: "Steam"),
        header: .logo,
        session: LauncherSessionBlock(elapsedText: "00:24:18", active: true)
      )

    case .updateAvailable, .patchNotes, .patchNotesEmpty, .patchNotesError:
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dash, label: "Launcher update", badge: "1.0.1"),
        header: .heading("Update available"),
        bodyText: "\(profile.displayName) 1.0.1 updates the launcher and game engine. \(profile.displayName) will restart to finish the update.",
        inlinePill: LauncherInlinePill(title: "Patch notes", symbolName: "doc.text", kind: .patchNotes, action: {})
      )

    case .ready, .fpsMenu, .settingsGraphics, .settingsConfig, .settingsGame, .settingsUpdates, .settingsRecovery,
         .settingsSavedNotice, .configErrorModal, .repairConfirmModal, .social, .legal, .licenseReader, .director:
      let fpsText = screen == .settingsSavedNotice ? "231 FPS" : "308 FPS"
      return LauncherStageState(
        status: LauncherStageStatus(indicator: .dot, label: "Ready to play", badge: "Steam"),
        header: .logo,
        headline: "Full game and QuakeWorld",
        summaryChips: [
          LauncherSummaryChip(id: "fps", symbolName: "display", text: fpsText),
          LauncherSummaryChip(id: "cfg", symbolName: "slider.horizontal.3", text: "Default config"),
        ],
        pinnedContent: AnyView(LauncherSegmentedControl(
          label: "Game mode",
          options: [
            .init(id: "solo", label: "Solo"),
            .init(id: "coop", label: "Co-op", disabledReason: "Requires a second player"),
            .init(id: "online", label: "Online", badge: "New"),
          ],
          selection: "online"
        ) { _ in })
      )
    }
  }

  private static func actionBar(screen: LauncherFixtureScreen) -> LauncherActionBar {
    switch screen {
    case .welcome:
      return LauncherActionBar(
        primary: .button("Get started", icon: LauncherActionIcon("arrow.right", placement: .trailing)) {}
      )

    case .steamSetup:
      return LauncherActionBar(
        primary: .button("Continue", icon: LauncherActionIcon("arrow.right", placement: .trailing)) {},
        secondary: LauncherSecondaryAction(title: "Back") {}
      )

    case .folderChoose, .folderMissing:
      return LauncherActionBar(
        primary: .button("Continue", icon: LauncherActionIcon("arrow.right", placement: .trailing), enabled: false) {},
        secondary: LauncherSecondaryAction(title: "Back") {}
      )

    case .folderVerified:
      return LauncherActionBar(
        primary: .button("Import & Play", icon: LauncherActionIcon("arrow.right", placement: .trailing)) {},
        secondary: LauncherSecondaryAction(title: "Back") {}
      )

    case .steamConsole:
      return LauncherActionBar(
        primary: .button("Open Steam Console", icon: LauncherActionIcon("arrow.up.right.square", placement: .leading)) {},
        secondary: LauncherSecondaryAction(title: "Back") {}
      )

    case .downloading, .importing, .installLogModal:
      return LauncherActionBar(
        primary: .button("Pause", icon: LauncherActionIcon("pause", placement: .leading)) {},
        secondary: LauncherSecondaryAction(title: "Show log") {}
      )

    case .playing:
      return LauncherActionBar(
        primary: .button("Focus game", icon: LauncherActionIcon("arrow.up.right", placement: .leading)) {},
        auxiliaryIcon: LauncherAuxiliaryIconAction(symbolName: "macwindow", accessibilityLabel: "Show Steam") {},
        secondary: LauncherSecondaryAction(title: "End session", width: 128) {}
      )

    case .updateAvailable, .patchNotes, .patchNotesEmpty, .patchNotesError:
      return LauncherActionBar(
        primary: .button("Update now", icon: LauncherActionIcon("arrow.right", placement: .trailing)) {},
        secondary: LauncherSecondaryAction(title: "Later") {}
      )

    default:
      return LauncherActionBar(
        primary: .button("Play", icon: LauncherActionIcon("play", placement: .leading)) {},
        secondary: LauncherSecondaryAction(title: "Show Steam") {}
      )
    }
  }

  private static func sourceCards(selectedID: String) -> [LauncherSourceCard] {
    [
      LauncherSourceCard(id: "steam", title: "Steam", symbolName: "arrow.down.to.line", selected: selectedID == "steam", select: {}),
      LauncherSourceCard(id: "folder", title: "Folder", symbolName: "folder", selected: selectedID == "folder", select: {}),
      LauncherSourceCard(id: "nquake", title: "nQuake", symbolName: "globe", selected: selectedID == "nquake", select: {}),
    ]
  }

  private static func sampleSettings(
    profile: LauncherProfile,
    fpsSelection: String,
    hudOn: Bool,
    skipOn: Bool
  ) -> LauncherSettingsModel {
    LauncherSettingsModel(
      sourceBadge: "Steam",
      tabs: [
        LauncherSettingsTab(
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
                  kind: .menu(
                    options: [
                      LauncherMenuOption(id: "154", label: "154"),
                      LauncherMenuOption(id: "231", label: "231"),
                      LauncherMenuOption(id: "308", label: "308"),
                      LauncherMenuOption(id: "uncapped", label: "Uncapped"),
                    ],
                    selectionID: fpsSelection,
                    onSelect: { _ in }
                  )
                ),
                LauncherSettingsRow(
                  id: "perf-hud",
                  title: "Performance HUD",
                  kind: .toggle(isOn: hudOn, onChange: { _ in })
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
                  subtitle: "Hold Option when opening \(profile.displayName) to show the launcher.",
                  kind: .toggle(isOn: skipOn, onChange: { _ in })
                ),
              ]
            ),
          ]
        ),
        LauncherSettingsTab(
          id: "config",
          title: "Config",
          symbolName: "doc.text",
          minimumButtonWidth: 115,
          sections: [
            LauncherSettingsSection(
              id: "config-files",
              title: "Config files",
              rows: [
                LauncherSettingsRow(
                  id: "default-config",
                  title: "Default config",
                  kind: .action(labels: LauncherActionLabels(idle: "Open Folder"), onTap: {})
                ),
                LauncherSettingsRow(
                  id: "import-config",
                  title: "Import config",
                  kind: .action(labels: LauncherActionLabels(idle: "Import...", busy: "Importing..."), onTap: {})
                ),
                LauncherSettingsRow(
                  id: "detected-config",
                  title: "nQuake config found",
                  kind: .action(labels: LauncherActionLabels(idle: "Import Config", busy: "Importing..."), onTap: {})
                ),
              ]
            ),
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
                    onTap: {}
                  )
                ),
              ]
            ),
          ]
        ),
        LauncherSettingsTab(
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
                  title: "Steam for Mac",
                  kind: .value(symbolName: "checkmark.circle", tone: .accent)
                ),
                LauncherSettingsRow(
                  id: "game-data",
                  title: "\(profile.displayName) data",
                  kind: .action(labels: LauncherActionLabels(idle: "Open Folder"), onTap: {})
                ),
                LauncherSettingsRow(
                  id: "game-source",
                  title: "Game source",
                  kind: .action(labels: LauncherActionLabels(idle: "Change..."), onTap: {})
                ),
              ]
            ),
            LauncherSettingsSection(
              id: "engine",
              title: "Engine",
              rows: [
                LauncherSettingsRow(
                  id: "engine-version",
                  title: "ezQuake 3.6.9",
                  kind: .value(symbolName: "cpu", tone: .accent)
                ),
              ]
            ),
          ]
        ),
        LauncherSettingsTab(
          id: "updates",
          title: "Updates",
          symbolName: "arrow.down.circle",
          minimumButtonWidth: 99,
          sections: [
            LauncherSettingsSection(
              id: "launcher-engine",
              title: "Launcher and engine",
              rows: [
                LauncherSettingsRow(
                  id: "current-version",
                  title: "\(profile.displayName) 1.0.0",
                  kind: .action(labels: LauncherActionLabels(idle: "Check now", busy: "Checking..."), onTap: {})
                ),
                LauncherSettingsRow(
                  id: "auto-checks",
                  title: "Automatic checks",
                  kind: .toggle(isOn: true, onChange: { _ in })
                ),
              ]
            ),
            LauncherSettingsSection(
              id: "previous-version",
              title: "Previous version",
              rows: [
                LauncherSettingsRow(
                  id: "rollback",
                  title: "Restore \(profile.displayName) 0.9.9",
                  kind: .action(labels: LauncherActionLabels(idle: "Roll back..."), onTap: {})
                ),
              ]
            ),
          ]
        ),
        LauncherSettingsTab(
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
                  kind: .toggle(isOn: false, onChange: { _ in })
                ),
                LauncherSettingsRow(
                  id: "collect-logs",
                  title: "Diagnostic logs",
                  kind: .action(labels: LauncherActionLabels(idle: "Collect logs...", busy: "Collecting..."), onTap: {})
                ),
              ]
            ),
            LauncherSettingsSection(
              id: "maintenance",
              title: "Maintenance",
              rows: [
                LauncherSettingsRow(
                  id: "repair",
                  title: "Repair installation",
                  kind: .action(labels: LauncherActionLabels(idle: "Repair..."), onTap: {})
                ),
                LauncherSettingsRow(
                  id: "start-fresh",
                  title: "Start fresh",
                  kind: .action(labels: LauncherActionLabels(idle: "Start fresh..."), onTap: {})
                ),
                LauncherSettingsRow(
                  id: "remove",
                  title: "Remove installation",
                  kind: .action(labels: LauncherActionLabels(idle: "Remove..."), onTap: {})
                ),
              ]
            ),
          ]
        ),
      ]
    )
  }

  private static func sampleNotices(for profile: LauncherProfile) -> [LauncherLicenseNotice] {
    [
      LauncherLicenseNotice(
        id: "gpl2",
        title: "\(profile.displayName) and ezQuake",
        subtitle: "GNU General Public License v2",
        versionLine: "Version 2, June 1991",
        body: "Copyright (C) 1989, 1991 Free Software Foundation, Inc., <https://fsf.org/>\n\nEveryone is permitted to copy and distribute verbatim copies of this license document, but changing it is not allowed.\n\nPreamble\n\nThe licenses for most software are designed to take away your freedom to share and change it. By contrast, the GNU General Public License is intended to guarantee your freedom to share and change free software - to make sure the software is free for all its users."
      ),
      LauncherLicenseNotice(
        id: "lgpl21",
        title: "applauncher",
        subtitle: "GNU Lesser General Public License v2.1",
        versionLine: "Version 2.1, February 1999",
        body: "Licensed under the GNU Lesser General Public License v2.1."
      ),
      LauncherLicenseNotice(
        id: "sparkle",
        title: "Sparkle",
        subtitle: "Updater notices",
        body: "Sparkle software update framework notices."
      ),
      LauncherLicenseNotice(
        id: "barlow",
        title: "Barlow Condensed",
        subtitle: "SIL Open Font License 1.1",
        body: "Barlow Condensed font family, licensed under the SIL Open Font License 1.1."
      ),
    ]
  }

  private static func sampleReleasesModel(
    profile: LauncherProfile,
    screen: LauncherFixtureScreen
  ) -> LauncherReleasesModel {
    let sampleEntries: [LauncherReleaseEntry] = [
      LauncherReleaseEntry(
        id: "\(profile.releasePrefix)1.0.1",
        tagName: "\(profile.releasePrefix)1.0.1",
        version: "1.0.1",
        title: "\(profile.displayName) 1.0.1",
        badge: .available,
        url: profile.releasesFallbackURL,
        blocks: LauncherReleaseMarkdownParser.parse(
          "- Find Discord servers and community sites in Social.\n- See your FPS cap and active config before you launch \(profile.displayName).\n- Read patch notes before installing an update."
        )
      ),
      LauncherReleaseEntry(
        id: "\(profile.releasePrefix)1.0.0",
        tagName: "\(profile.releasePrefix)1.0.0",
        version: "1.0.0",
        title: "\(profile.displayName) 1.0.0",
        badge: .installed,
        url: profile.releasesFallbackURL,
        blocks: LauncherReleaseMarkdownParser.parse(
          "- Import \(profile.displayName) from Steam or an existing folder.\n- Download Episode One with nQuake Free.\n- Run ezQuake 3.6.9 natively on Apple silicon.\n- Set the frame cap to 154, 231, 308 FPS or Uncapped."
        )
      ),
    ]

    let state: LauncherReleasesState
    switch screen {
    case .patchNotesEmpty:
      state = .empty
    case .patchNotesError:
      state = .failed(message: "Could not reach GitHub Releases. Check your connection and try again.", cached: [])
    default:
      state = .loaded(entries: sampleEntries, stale: false)
    }

    return LauncherReleasesModel(
      state: state,
      installedVersion: "1.0.0",
      offeredVersion: "1.0.1",
      githubURL: profile.releasesFallbackURL,
      onRetry: {}
    )
  }

  private static func sampleModal(for screen: LauncherFixtureScreen) -> LauncherModal? {
    switch screen {
    case .configErrorModal:
      return LauncherModal(
        id: "config-error",
        title: "No config files found",
        body: .message("Choose the ezquake/configs folder containing your .cfg files. Your active config is unchanged."),
        primaryAction: LauncherModalButton(title: "Done", role: .primary, action: {}),
        onDismiss: {}
      )
    case .repairConfirmModal:
      return LauncherModal(
        id: "repair-confirm",
        title: "Repair installation?",
        body: .message("Replace the engine and keep your game files and settings."),
        primaryAction: LauncherModalButton(title: "Repair", role: .primary, action: {}),
        secondaryAction: LauncherModalButton(title: "Cancel", role: .secondary, action: {}),
        onDismiss: {}
      )
    case .installLogModal:
      return LauncherModal(
        id: "install-log",
        title: "Installation log",
        body: .log([
          "Game files verified",
          "pak0.pak and pak1.pak copied",
          "Preparing ezQuake",
        ]),
        primaryAction: LauncherModalButton(title: "Done", role: .primary, action: {}),
        onDismiss: {}
      )
    default:
      return nil
    }
  }
}
