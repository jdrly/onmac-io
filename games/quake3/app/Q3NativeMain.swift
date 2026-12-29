import AppKit
import CoreGraphics
import SwiftUI

@MainActor
enum Q3NativeSetup {
  static func config() -> (gameID: String, script: URL?) {
    let resources = Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
    let conf = (try? String(contentsOf: resources.appendingPathComponent("first-start.conf"), encoding: .utf8)).map(Backend.values) ?? [:]
    let environment = ProcessInfo.processInfo.environment
    let gameID = environment["FIRSTSTART_GAME"] ?? conf["game"] ?? Q3NativeArt.gameID
    let script: URL?
    if let path = environment["FIRSTSTART_SCRIPT"], path.hasPrefix("/") {
      script = URL(fileURLWithPath: path)
    } else if let path = conf["script"], !path.isEmpty {
      script = resources.appendingPathComponent(path)
    } else {
      script = nil
    }
    return (gameID, script)
  }

  static func model() -> Q3NativeOnboardingModel {
    let cfg = config()
    let model = Q3NativeOnboardingModel(script: cfg.script)
    if cfg.script == nil {
      model.problem = "This copy of \(Q3NativeArt.name) is missing its setup configuration and cannot import files."
    }
    return model
  }
}

final class Q3NativeDelegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct Q3NativeApp: App {
  @NSApplicationDelegateAdaptor(Q3NativeDelegate.self) private var delegate
  @StateObject private var model = Q3NativeSetup.model()

  var body: some Scene {
    Window(Q3NativeArt.name, id: "first-start") {
      Q3NativeOnboardingWindow(model: model)
        .launcherWindow()
        .containerBackground(LauncherProfile.q3.palette.base, for: .window)
        .preferredColorScheme(.dark)
        .onAppear {
          model.start()
          Q3NativeUpdates.windowOpened()
        }
        .onDisappear {
          model.stop()
        }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(
      width: LauncherShellMetrics.referenceWidth,
      height: LauncherShellMetrics.referenceHeight
    )
    .windowResizability(.contentSize)
    .windowBackgroundDragBehavior(.enabled)
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandGroup(after: .appInfo) {
        Button("Check for Updates…") { Q3NativeUpdates.checkNow() }
          .disabled(!Q3NativeUpdates.hasFeed)
        Divider()
        Button("Open Mods Folder") {
          model.openModsFolder()
        }
        .disabled(model.modsDir == nil)
        Button(model.collectingLogs ? "Collecting Logs…" : "Collect Logs…") {
          model.collectLogs()
        }
        .disabled(model.collectingLogs)
      }
    }
  }
}

@MainActor
enum Q3NativeFastPath {
  enum Decision: Equatable, Sendable {
    case showWindow(reason: String)
    case handover(metalHUD: Bool, frameCap: Q3NativeFrameCap, mod: String, debugLogging: Bool)
  }

  static func optionKeyHeld() -> Bool {
    CGEventSource.flagsState(.hidSystemState).contains(.maskAlternate)
  }

  static var updatePromptPending: Bool {
    Q3NativeUpdates.broughtForAnUpdate ||
      (Q3NativeUpdates.marker.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
  }

  static func evaluate(
    status: [String: String],
    optionHeld: Bool,
    updatePending: Bool,
    launchedByAppLauncher: Bool
  ) -> Decision {
    guard launchedByAppLauncher else { return .showWindow(reason: "not launched by launcher") }
    guard !optionHeld else { return .showWindow(reason: "option held") }
    guard !updatePending else { return .showWindow(reason: "update pending") }
    guard status["ready"] == "1" else { return .showWindow(reason: "game files not ready") }
    guard status["pref_skip_launcher"] == "1" else { return .showWindow(reason: "skip_launcher disabled") }
    let metalHUD = status["pref_metal_hud"] == "1"
    let frameCap = Q3NativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .fps125
    let debugLogging = status["pref_debug_logging"] == "1"
    let availableMods = Q3NativeMod.parseList(status["mods_list"])
    let savedMod = status["pref_mod"] ?? status["mod_selected"] ?? "baseq3"
    let launchMod = Q3NativeOnboardingModel.resolvedLaunchMod(selected: savedMod, availableMods: availableMods)
    return .handover(metalHUD: metalHUD, frameCap: frameCap, mod: launchMod, debugLogging: debugLogging)
  }

  static func runScriptSync(script: URL, arguments: [String], environment: [String: String]) -> (output: String, code: Int32) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = [script.path] + arguments
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
      try process.run()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    } catch {
      return ("", -1)
    }
  }

  static func isSkipLauncherEnabled(script: URL, environment: [String: String]) -> Bool {
    if let q3nWork = environment["Q3N_WORK"], !q3nWork.isEmpty {
      let prefsURL = URL(fileURLWithPath: q3nWork).appendingPathComponent("prefs.conf")
      guard let contents = try? String(contentsOf: prefsURL, encoding: .utf8) else { return false }
      return Backend.values(contents)["skip_launcher"] == "1"
    }
    let result = runScriptSync(script: script, arguments: ["prefs", "get", "skip_launcher"], environment: environment)
    guard result.code == 0 else { return false }
    return result.output.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
  }

  static func readStatusSync(script: URL, environment: [String: String]) -> [String: String] {
    let result = runScriptSync(script: script, arguments: ["source"], environment: environment)
    guard result.code == 0 else { return [:] }
    return Backend.values(result.output)
  }

  static func tryImmediateHandover(
    optionHeld: Bool? = nil,
    updatePending: Bool? = nil,
    launchedByAppLauncher: Bool? = nil,
    script: URL? = nil,
    environment: [String: String]? = nil
  ) {
    let resolvedOptionHeld = optionHeld ?? optionKeyHeld()
    let resolvedUpdatePending = updatePending ?? updatePromptPending
    let resolvedLaunched = launchedByAppLauncher ?? (applauncher_is_window() != 0)
    let resolvedEnvironment = environment ?? ProcessInfo.processInfo.environment
    guard resolvedLaunched, !resolvedOptionHeld, !resolvedUpdatePending else { return }
    guard let resolvedScript = script ?? Q3NativeSetup.config().script else { return }
    guard isSkipLauncherEnabled(script: resolvedScript, environment: resolvedEnvironment) else { return }
    let status = readStatusSync(script: resolvedScript, environment: resolvedEnvironment)
    guard case let .handover(metalHUD, frameCap, mod, debugLogging) = evaluate(
      status: status,
      optionHeld: resolvedOptionHeld,
      updatePending: resolvedUpdatePending,
      launchedByAppLauncher: resolvedLaunched
    ) else {
      return
    }
    Q3NativeOnboardingModel.applyLaunchEnvironment(
      metalHUD: metalHUD,
      frameCap: frameCap,
      mod: mod,
      debugLogging: debugLogging,
      homeDir: status["home_dir"],
      environment: resolvedEnvironment
    )
    _ = applauncher_play(CommandLine.unsafeArgv)
  }
}

@main
enum Q3NativeMain {
  @MainActor static func main() {
    let arguments = CommandLine.arguments
    if let i = arguments.firstIndex(of: "--render"), i + 1 < arguments.count {
      Q3NativeRender.run(into: URL(fileURLWithPath: arguments[i + 1]))
    } else if let i = arguments.firstIndex(of: "--drive"), i + 1 < arguments.count {
      Q3NativeDrive.run(mode: arguments[i + 1])
    } else if arguments.contains("--test-handover") {
      Q3NativeDrive.run(mode: "skip-launcher")
    } else if arguments.contains("--check-updates") {
      Q3NativeUpdates.check()
    } else {
      Q3NativeFastPath.tryImmediateHandover()
      Kit.registerFonts()
      Q3NativeApp.main()
    }
  }
}

@MainActor
enum Q3NativeRender {
  static func run(into folder: URL) {
    NSApplication.shared.setActivationPolicy(.prohibited)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard Kit.registerFonts() else { fail("the display face (\(Kit.displayFont)) is not in \(Kit.resources.path)/Fonts") }

    let q3Home = "~/Library/Application Support/Quake3"
    let homeCfg = "\(q3Home)/baseq3"
    let depotDir = "~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2200/depot_2201"
    let taDepotDir = "~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2350/depot_2351"
    let steamCommonDir = "~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/common/Quake 3 Arena"

    let empty = [
      "ready": "0",
      "source": "",
      "baseq3_ready": "0",
      "baseq3_paks": "0",
      "missionpack_ready": "0",
      "missionpack_paks": "0",
      "depot": "absent",
      "depot_dir": depotDir,
      "depot_paks": "0",
      "depot_copied": "0",
      "steam": "absent",
      "steam_dir": steamCommonDir,
      "ta_depot": "absent",
      "ta_depot_dir": taDepotDir,
      "ta_depot_paks": "0",
      "ta_steam": "absent",
      "folder_state": "none",
      "home_dir": q3Home,
      "mods_dir": q3Home,
      "mod_selected": "baseq3",
      "mod_selected_name": "Quake III Arena",
      "mods_count": "1",
      "mods_ids": "baseq3",
      "mods_list": "baseq3:Quake III Arena",
      "mod_catalog": "cpma:CPMA 1.53:16.9 MB:0|cpma-mappack:CPMA Mappack:122.5 MB:0|osp:OSP 1.03a:55.9 MB:0|defrag:DeFRaG 1.91.27:4.0 MB:0",
      "home_config_present": "no",
      "home_config_dir": homeCfg,
      "pref_fps": "125",
      "pref_metal_hud": "0",
      "pref_skip_launcher": "0",
      "pref_debug_logging": "0",
      "pref_mod": "baseq3",
      "busy": "",
    ]

    let readyDepot = empty.merging([
      "ready": "1",
      "source": "depot",
      "data": "~/Library/Application Support/Quakes on Mac/games/quake3/data/current",
      "baseq3_ready": "1",
      "baseq3_paks": "9",
      "in_use_path": depotDir,
      "in_use_label": "Steam (macOS)",
      "depot": "found",
      "depot_paks": "9",
      "depot_copied": "1",
    ]) { $1 }

    let readyWithMods = readyDepot.merging([
      "missionpack_ready": "1",
      "missionpack_paks": "1",
      "mods_count": "5",
      "mods_ids": "baseq3,missionpack,cpma,defrag,osp",
      "mods_list": "baseq3:Quake III Arena|missionpack:Team Arena|cpma:CPMA|defrag:DeFRaG|osp:OSP",
      "mod_catalog": "cpma:CPMA 1.53:16.9 MB:1|cpma-mappack:CPMA Mappack:122.5 MB:0|osp:OSP 1.03a:55.9 MB:1|defrag:DeFRaG 1.91.27:4.0 MB:1",
      "pref_fps": "125",
      "pref_mod": "baseq3",
    ]) { $1 }

    let readyWithTAAvailable = readyDepot.merging([
      "ta_depot": "found",
      "ta_depot_paks": "1",
    ]) { $1 }

    let steamFoundWithConfig = empty.merging([
      "steam": "found",
      "steam_paks": "9",
      "detected_config_dir": "\(steamCommonDir)/baseq3",
      "detected_config_label": "Steam (macOS)",
      "detected_config_count": "2",
    ]) { $1 }

    let readyDebugAndConfig = readyWithMods.merging([
      "home_config_present": "yes",
      "pro_defaults_applied": "1",
      "imported_config_from": "\(steamCommonDir)/baseq3",
      "detected_config_dir": "\(steamCommonDir)/baseq3",
      "detected_config_label": "Steam (macOS)",
      "detected_config_count": "2",
      "pref_fps": "0",
      "pref_metal_hud": "1",
      "pref_skip_launcher": "1",
      "pref_debug_logging": "1",
      "pref_mod": "cpma",
      "mod_selected": "cpma",
      "mod_selected_name": "CPMA",
    ]) { $1 }

    let watchingSnap = Q3NativeDepotSnapshot(
      depotExists: true,
      expectedPaks: 9,
      validPaks: 6,
      presentPaks: 7,
      totalBytes: 342_000_000,
      hasTempFiles: false,
      stable: false
    )

    let readySnap = Q3NativeDepotSnapshot(
      depotExists: true,
      expectedPaks: 9,
      validPaks: 9,
      presentPaks: 9,
      requiredReady: true,
      totalBytes: 492_000_000,
      hasTempFiles: false,
      stable: true
    )

    let watchingTASnap = Q3NativeDepotSnapshot(
      depotExists: true,
      expectedPaks: 1,
      validPaks: 0,
      presentPaks: 1,
      requiredReady: false,
      hasInvalidPaks: true,
      totalBytes: 215_000_000,
      hasTempFiles: true,
      stable: false
    )

    let samplePatchNotes = LauncherReleasesModel(
      state: .loaded(entries: [
        LauncherReleaseEntry(
          id: "quake3-v1.0.1",
          tagName: "quake3-v1.0.1",
          version: "1.0.1",
          title: "Quake III Arena 1.0.1",
          badge: .available,
          url: LauncherProfile.q3.releasesFallbackURL,
          blocks: LauncherReleaseMarkdownParser.parse(
            "- Find CPMA Discord and community sites in Social.\n- Switch mods, FPS cap, and active config from the unified launcher.\n- Read patch notes before installing an update."
          )
        ),
        LauncherReleaseEntry(
          id: "quake3-v1.0.0",
          tagName: "quake3-v1.0.0",
          version: "1.0.0",
          title: "Quake III Arena 1.0.0",
          badge: .installed,
          url: LauncherProfile.q3.releasesFallbackURL,
          blocks: LauncherReleaseMarkdownParser.parse(
            "- Import Quake III Arena and Team Arena from Steam or an existing folder.\n- Install CPMA, OSP, and DeFRaG directly from the mod catalog.\n- Run natively on Apple silicon with 125 FPS classic or Uncapped frame rates."
          )
        ),
      ]),
      installedVersion: "1.0.0",
      offeredVersion: "1.0.1",
      githubURL: LauncherProfile.q3.releasesFallbackURL
    )

    typealias M = Q3NativeOnboardingModel
    let readyModel = M(status: readyDepot, choice: .depot, phase: .choices, steamApp: .running, autoCloned: true, openedOn: .depot)
    let readyModsModel = M(status: readyWithMods, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot)
    let readyConfigModel = M(status: readyDebugAndConfig, choice: .depot, phase: .choices, steamApp: .running, configNotice: "Applied", openedOn: .depot)

    let states: [(String, Q3NativeOnboardingWindow)] = [
      ("q3n-1-first-launch-depot", Q3NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
      ("q3n-2-depot-guide-watching", Q3NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .depotGuide(.baseq3), steamApp: .running, depotSnapshot: watchingSnap, copiedFeedback: true)
      )),
      ("q3n-3-depot-guide-cloning", Q3NativeOnboardingWindow(
        model: M(status: empty.merging(["import_bytes": "312000000", "import_total": "492000000"]) { $1 }, choice: .depot, phase: .depotGuide(.baseq3), steamApp: .running, depotSnapshot: readySnap, using: true)
      )),
      ("q3n-4-ready-baseq3", Q3NativeOnboardingWindow(model: readyModel)),
      ("q3n-5-ready-with-mods", Q3NativeOnboardingWindow(model: readyModsModel)),
      ("q3n-6-team-arena-found", Q3NativeOnboardingWindow(
        model: M(status: readyWithTAAvailable, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot)
      )),
      ("q3n-7-team-arena-depot-guide", Q3NativeOnboardingWindow(
        model: M(status: readyDepot, choice: .depot, phase: .depotGuide(.missionpack), steamApp: .running, taDepotSnapshot: watchingTASnap, copiedFeedback: true, openedOn: .depot)
      )),
      ("q3n-8-steam-library-found", Q3NativeOnboardingWindow(
        model: M(status: steamFoundWithConfig, choice: .steam, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
      ("q3n-9-folder-missing-pak", Q3NativeOnboardingWindow(
        model: M(status: empty.merging(["folder": "~/Downloads", "folder_state": "missing", "folder_message": "No baseq3/pak0.pk3..pak8.pk3 in that folder."]) { $1 }, choice: .folder, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
      ("q3n-10-first-launch-steam-absent", Q3NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .choices, steamApp: .absent),
        setupStep: .steamAction
      )),
      ("q3n-11-welcome", Q3NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .choices, steamApp: .running),
        setupStep: .welcome
      )),
      ("q3n-12-settings-graphics", Q3NativeOnboardingWindow(
        model: readyConfigModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "graphics")
      )),
      ("q3n-13-settings-config", Q3NativeOnboardingWindow(
        model: M(status: readyWithMods.merging([
          "home_config_present": "yes",
          "detected_config_dir": "\(steamCommonDir)/baseq3",
          "detected_config_label": "Steam (macOS)",
          "detected_config_count": "2",
        ]) { $1 }, choice: .depot, phase: .choices, steamApp: .running, configNotice: "Synced", openedOn: .depot),
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "config")
      )),
      ("q3n-14-settings-game", Q3NativeOnboardingWindow(
        model: readyModsModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "game")
      )),
      ("q3n-15-settings-game-mod-installing", Q3NativeOnboardingWindow(
        model: M(status: readyDepot, choice: .depot, phase: .choices, steamApp: .running, installingModID: "cpma", selectedCatalogModID: "cpma", openedOn: .depot),
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "game")
      )),
      ("q3n-16-settings-game-mod-error", Q3NativeOnboardingWindow(
        model: M(status: readyDepot, choice: .depot, phase: .choices, steamApp: .running, selectedCatalogModID: "cpma", modsProblem: "Download failed for CPMA 1.53.", openedOn: .depot),
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "game")
      )),
      ("q3n-17-settings-updates", Q3NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "updates")
      )),
      ("q3n-18-settings-recovery", Q3NativeOnboardingWindow(
        model: readyConfigModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "recovery")
      )),
      ("q3n-19-social", Q3NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .social)
      )),
      ("q3n-20-legal", Q3NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .legal)
      )),
      ("q3n-21-license-reader", Q3NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .legal, selectedLicenseID: "gpl2")
      )),
      ("q3n-22-update-available", Q3NativeOnboardingWindow(
        model: readyModel,
        offerVersion: "1.0.1",
        releases: samplePatchNotes
      )),
      ("q3n-23-patch-notes", Q3NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .patchNotes),
        offerVersion: "1.0.1",
        releases: samplePatchNotes
      )),
      ("q3n-24-folder-verified", Q3NativeOnboardingWindow(
        model: M(status: empty.merging(["folder": "~/Games/Quake III Arena", "folder_state": "ok", "folder_missionpack": "1", "folder_message": "baseq3 pak0.pk3..pak8.pk3 and Team Arena found."]) { $1 }, choice: .folder, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
    ]

    for (name, view) in states {
      KitPicture.write(
        view.frame(
          width: LauncherShellMetrics.referenceWidth,
          height: LauncherShellMetrics.referenceHeight
        ),
        background: LauncherProfile.q3.palette.base,
        to: folder.appendingPathComponent("\(name).png")
      )
    }
    print("rendered \(states.count) pictures into \(folder.path)")
  }

  private static func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("FirstStart: \(message)\n".utf8))
    exit(1)
  }
}

@MainActor
enum Q3NativeDrive {
  @MainActor
  private final class DriveState {
    var copied: [String] = []
    var openedURLs: [String] = []
    var openedSteamCount = 0
    var steamFailed: (@MainActor (String) -> Void)?
    var activatedCount = 0
    var steamState: Q3NativeOnboardingModel.SteamAppState = .running
    var looked = false
    var revealed: [String] = []
    var importDone = false
    var importOK = false
    var defaultsDone = false
    var defaultsOK = false
    var syncDone = false
    var syncOK = false
    var alertZip: String?
    var alertProblem: String?
    var alertCount = 0
    var collectDone = false
    var modInstallDone = false
    var modInstallOK = false
    var duplicateRefused = false
    var modFailDone = false
    var modFailOK = true
  }

  static func run(mode: String) -> Never {
    NSApplication.shared.setActivationPolicy(.prohibited)
    if mode == "skip-launcher" {
      runSkipLauncher()
    }

    let model = Q3NativeSetup.model()
    let state = DriveState()
    model.copyToClipboard = { state.copied.append($0) }
    model.openURL = { url in state.openedURLs.append(url.absoluteString); return true }
    model.openSteamApp = { state.openedSteamCount += 1; state.steamFailed = $0; return true }
    model.activateWindow = { state.activatedCount += 1 }
    model.probeSteamApp = { state.steamState }

    model.start()
    guard wait(15, until: { model.loaded }) else {
      print("not handed over: the script gave no status")
      exit(2)
    }

    if mode == "watch" {
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      let depot = model.depotURL
      let baseq3 = depot.appendingPathComponent("baseq3")
      state.steamState = .running
      model.refreshSteamApp()

      model.startSteamDepotGuide(for: .baseq3)
      check("guide transitions to depotGuide(.baseq3)", model.phase == .depotGuide(.baseq3))
      check("copied download_depot 2200 2201 command", state.copied == [Q3NativeArt.depotCommand] && model.copiedFeedback)
      check("opened steam://open/console", state.openedURLs == [Q3NativeArt.steamConsoleURL.absoluteString])

      try? FileManager.default.createDirectory(at: baseq3, withIntermediateDirectories: true)
      for i in 0..<5 {
        writeZip(baseq3.appendingPathComponent("pak\(i).pk3"), size: 256, withEOCD: true)
      }
      _ = wait(LauncherWatchTiming.current.settle, until: { model.autoCloned || model.using })
      check("partial depot (pak0..pak4) does not trigger clone", !model.autoCloned && !model.using && model.phase == .depotGuide(.baseq3))

      for i in 5..<8 {
        writeZip(baseq3.appendingPathComponent("pak\(i).pk3"), size: 256, withEOCD: true)
      }
      writeZip(baseq3.appendingPathComponent("pak8.pk3"), size: 256, withEOCD: false)
      _ = wait(LauncherWatchTiming.current.settle, until: { model.autoCloned || model.using })
      check("pak8.pk3 missing ZIP EOCD does not trigger clone", !model.autoCloned && !model.using && model.phase == .depotGuide(.baseq3))

      writeZip(baseq3.appendingPathComponent("pak8.pk3"), size: 256, withEOCD: true)
      let downloadingURL = baseq3.appendingPathComponent("pak8.pk3.downloading")
      FileManager.default.createFile(atPath: downloadingURL.path, contents: Data([1, 2, 3, 4]))
      _ = wait(LauncherWatchTiming.current.settle, until: { model.autoCloned || model.using })
      check("baseq3/.downloading temp file blocks clone", !model.autoCloned && !model.using && model.phase == .depotGuide(.baseq3))
      check("activateWindow not called while waiting in depotGuide", state.activatedCount == 0)

      try? FileManager.default.removeItem(at: downloadingURL)
      if ProcessInfo.processInfo.environment["FIRSTSTART_FAIL_DEPOT_ONCE"] == "1" {
        let failed = wait(10, until: { model.problem != nil && !model.using })
        check("failed depot import stays in depotGuide with problem set", failed && model.phase == .depotGuide(.baseq3) && !model.autoCloned)
        _ = wait(LauncherWatchTiming.current.settle, until: { model.using || model.autoCloned })
        check("afterFailure guard prevents immediate retry loop on unchanged depot", !model.using && !model.autoCloned && model.phase == .depotGuide(.baseq3))
        model.retryDepotImport(for: .baseq3)
      }
      let cloned = wait(15, until: { model.autoCloned && model.readyOn == .depot && model.phase == .choices })
      check("live watcher auto-clones once all 9 valid ZIP paks stabilize", cloned)
      check("activateWindow called once when depot auto-import returns to choices", state.activatedCount == 1)
      check("no problem reported after auto-clone", model.problem == nil)

      state.steamState = .stopped
      model.refreshSteamApp()
      model.triggerOpenSteam()
      check("triggerOpenSteam invokes Steam launcher hook", state.openedSteamCount == 1 && model.openingSteam)
      state.steamFailed?("Steam is damaged.")
      check("a Steam that does not open is reported and can be tried again",
            !model.openingSteam && (model.problem ?? "").contains("Steam is damaged."))

      state.steamState = .absent
      model.refreshSteamApp()
      model.openGetSteam()
      check("openGetSteam opens Steam download URL", state.openedURLs.last == Q3NativeArt.getSteamURL.absoluteString)

      print(failures == 0 ? "q3-native watch: all hold" : "q3-native watch: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "watch-ta" {
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      let taDepot = model.taDepotURL
      let mp = taDepot.appendingPathComponent("missionpack")
      state.steamState = .running
      model.refreshSteamApp()

      model.startSteamDepotGuide(for: .missionpack)
      check("guide transitions to depotGuide(.missionpack)", model.phase == .depotGuide(.missionpack))
      check("copied download_depot 2350 2351 command", state.copied == [Q3NativeArt.teamArenaDepotCommand] && model.copiedFeedback)
      check("opened steam://open/console", state.openedURLs == [Q3NativeArt.steamConsoleURL.absoluteString])

      try? FileManager.default.createDirectory(at: mp, withIntermediateDirectories: true)
      writeZip(mp.appendingPathComponent("pak0.pk3"), size: 256, withEOCD: false)
      _ = wait(LauncherWatchTiming.current.settle, until: { model.autoCloned || model.importingTeamArena })
      check("incomplete missionpack/pak0.pk3 (missing EOCD) does not trigger import", !model.autoCloned && !model.importingTeamArena)

      writeZip(mp.appendingPathComponent("pak0.pk3"), size: 256, withEOCD: true)
      writeZip(mp.appendingPathComponent("pak1.pk3"), size: 256, withEOCD: false)
      _ = wait(LauncherWatchTiming.current.settle, until: { model.autoCloned || model.importingTeamArena })
      check("truncated optional missionpack/pak1.pk3 blocks import", !model.autoCloned && !model.importingTeamArena)

      let tmpURL = mp.appendingPathComponent("pak0.pk3.tmp")
      FileManager.default.createFile(atPath: tmpURL.path, contents: Data([1, 2, 3]))
      FileManager.default.createFile(atPath: mp.appendingPathComponent("q3config.cfg").path, contents: Data("seta name \"RetailTA\"\n".utf8))
      try? FileManager.default.removeItem(at: mp.appendingPathComponent("pak1.pk3"))
      _ = wait(LauncherWatchTiming.current.settle, until: { model.autoCloned || model.importingTeamArena })
      check("missionpack/.tmp temp file blocks import", !model.autoCloned && !model.importingTeamArena)

      try? FileManager.default.removeItem(at: tmpURL)
      let imported = wait(15, until: { model.autoCloned && model.missionpackReady && model.phase == .choices })
      check("live watcher auto-imports single-pak Steam Team Arena once missionpack/pak0.pk3 stabilizes", imported)
      check("activateWindow called once when Team Arena auto-import completes", state.activatedCount == 1)
      check("Game / Mod picker exposes Team Arena after import", model.showModPicker && model.mods.contains { $0.id == "missionpack" })
      check("no problem reported after Team Arena auto-import", model.problem == nil)

      print(failures == 0 ? "q3-native watch-ta: all hold" : "q3-native watch-ta: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "folder" {
      if let folder = ProcessInfo.processInfo.environment["FIRSTSTART_FOLDER"] {
        model.look(at: folder) { state.looked = true }
        _ = wait(15, until: { state.looked })
        print("looked at the folder: \(model.folderState), \(model.folderMessage)")
        fflush(stdout)
        if ProcessInfo.processInfo.environment["FIRSTSTART_BACK"] == "1" { model.cancelSourceChange() }
      }
      guard model.canPlaySelected else {
        print("not handed over: Play is not available with this folder")
        exit(4)
      }
      model.play()
      _ = wait(30, until: { model.problem != nil })
      print("not handed over: \(model.problem ?? "nothing happened in 30 s")")
      exit(3)
    }

    if mode == "launch-options" {
      let env = ProcessInfo.processInfo.environment
      let wantHUD = (env["FIRSTSTART_METAL_HUD"] ?? "1") == "1"
      let wantFPS = Q3NativeFrameCap(rawValue: env["FIRSTSTART_FPS"] ?? "0") ?? .uncapped
      let wantMod = env["FIRSTSTART_MOD"] ?? "baseq3"
      let wantDebug = (env["FIRSTSTART_DEBUG_LOGGING"] ?? "0") == "1"
      guard !model.homeConfigPresent else {
        print("FAIL: config was unexpectedly present before launch")
        exit(5)
      }
      model.setMetalHUD(wantHUD)
      model.setFrameCap(wantFPS)
      model.setSelectedMod(wantMod)
      model.setSkipLauncher(false)
      model.setDebugLogging(wantDebug)
      guard wait(15, until: { !model.hasPendingPrefsSave }) else {
        print("FAIL: prefs save did not finish")
        exit(5)
      }
      guard model.prefsProblem == nil else {
        print("FAIL: prefs save reported error: \(model.prefsProblem ?? "")")
        exit(5)
      }
      model.refresh()
      let expectedHUD = wantHUD ? "1" : "0"
      let expectedDebug = wantDebug ? "1" : "0"
      let expectedMod = Q3NativeOnboardingModel.resolvedLaunchMod(selected: wantMod, availableMods: model.mods)
      guard wait(15, until: {
        model.status["pref_metal_hud"] == expectedHUD &&
          model.status["pref_fps"] == wantFPS.rawValue &&
          model.status["pref_mod"] == expectedMod &&
          model.status["pref_debug_logging"] == expectedDebug
      }) else {
        print("FAIL: refreshed status did not reflect saved prefs")
        exit(5)
      }
      guard !model.homeConfigPresent else {
        print("FAIL: config was unexpectedly auto-imported")
        exit(5)
      }
      guard model.canPlaySelected else {
        print("not handed over: Play is not available")
        exit(4)
      }
      fflush(stdout)
      model.play()
      _ = wait(30, until: { model.problem != nil })
      print("not handed over: \(model.problem ?? "nothing happened in 30 s")")
      exit(3)
    }

    if mode == "config-import" {
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      model.revealFolder = { url in
        state.revealed.append(url.path)
        return true
      }
      check("starts with clean default config (not auto-imported)", !model.homeConfigPresent && model.importedConfigFrom == nil)
      check("detected external config is surfaced", model.detectedConfigDir != nil && model.detectedConfigCount > 0)
      model.openConfigFolder()
      check("Open Folder invokes revealFolder hook for home_config_dir",
            model.homeConfigDir != nil && state.revealed == [model.homeConfigDir ?? ""] && model.configProblem == nil)
      model.openModsFolder()
      check("Open Mods Folder invokes revealFolder hook for mods_dir",
            model.modsDir != nil && state.revealed.last == model.modsDir && model.modsProblem == nil)

      model.importDetectedConfig { ok in
        state.importOK = ok
        state.importDone = true
      }
      _ = wait(15, until: { state.importDone })
      check("explicit importDetectedConfig succeeds", state.importDone && state.importOK && model.configProblem == nil)
      check("status reflects imported config after explicit import",
            model.homeConfigPresent && model.importedConfigFrom != nil)

      model.applyProDefaults { ok in
        state.defaultsOK = ok
        state.defaultsDone = true
      }
      _ = wait(15, until: { state.defaultsDone })
      check("applyProDefaults succeeds and sets Applied notice",
            state.defaultsDone && state.defaultsOK && model.configProblem == nil && model.configNotice == "Applied")

      model.syncConfigToMods { ok in
        state.syncOK = ok
        state.syncDone = true
      }
      _ = wait(15, until: { state.syncDone })
      check("syncConfigToMods succeeds and sets Synced notice",
            state.syncDone && state.syncOK && model.configProblem == nil && model.configNotice == "Synced")

      print(failures == 0 ? "q3-native config-import: all hold" : "q3-native config-import: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "collect-logs" {
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      model.screenLimitProvider = { "120 8.3 16.7" }
      model.presentCollectLogsResult = { zip, problem in
        state.alertZip = zip
        state.alertProblem = problem
        state.alertCount += 1
      }
      model.collectLogs { _, _ in
        state.collectDone = true
      }
      check("collectingLogs becomes true while collecting", model.collectingLogs || state.collectDone)
      _ = wait(15, until: { state.collectDone })
      check("collectLogs finishes and clears collectingLogs", state.collectDone && !model.collectingLogs)
      check("presentCollectLogsResult invoked once with zip path and no error",
            state.alertCount == 1 && state.alertProblem == nil && (state.alertZip.map { FileManager.default.fileExists(atPath: $0) } ?? false))
      print(failures == 0 ? "q3-native collect-logs: all hold" : "q3-native collect-logs: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "mod-install" {
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      check("catalog exposes all 4 official mods",
            model.modCatalog.map(\.id) == ["cpma", "cpma-mappack", "osp", "defrag"])
      check("osp is initially not installed",
            model.modCatalog.first(where: { $0.id == "osp" })?.installed == false)

      model.selectCatalogMod("osp")
      check("selectCatalogMod updates selectedCatalogModID to osp", model.selectedCatalogModID == "osp")

      model.installSelectedCatalogMod { ok in
        state.modInstallOK = ok
        state.modInstallDone = true
      }
      check("isInstallingMod is true with osp active immediately after start",
            model.isInstallingMod && model.installingModID == "osp")

      model.installMod("defrag") { ok in
        state.duplicateRefused = !ok
      }
      check("duplicate mod install is refused while busy", state.duplicateRefused)

      model.play()
      check("play is refused while mod install is busy", model.playing == nil)

      _ = wait(15, until: { state.modInstallDone })
      check("mod install finishes cleanly and clears busy state",
            state.modInstallDone && state.modInstallOK && !model.isInstallingMod && model.modsProblem == nil)
      check("Game / Mod picker refreshes with osp immediately after install",
            model.showModPicker && model.mods.contains { $0.id == "osp" })
      check("mod catalog marks osp as installed after refresh",
            model.modCatalog.first(where: { $0.id == "osp" })?.installed == true)

      model.selectCatalogMod("defrag")
      model.installSelectedCatalogMod { ok in
        state.modFailOK = ok
        state.modFailDone = true
      }
      _ = wait(15, until: { state.modFailDone })
      check("failed mod install reports inline modsProblem and clears busy state",
            state.modFailDone && !state.modFailOK && !model.isInstallingMod &&
              (model.modsProblem?.contains("download failed") == true))

      print(failures == 0 ? "q3-native mod-install: all hold" : "q3-native mod-install: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "play" {
      guard model.canPlaySelected else {
        print("not handed over: Play is not available")
        exit(4)
      }
      model.play()
      _ = wait(30, until: { model.problem != nil })
      print("not handed over: \(model.problem ?? "nothing happened in 30 s")")
      exit(3)
    }

    print("q3-native drive mode is watch, watch-ta, folder, play, launch-options, config-import, collect-logs, mod-install, or skip-launcher")
    exit(64)
  }

  private static func runSkipLauncher() -> Never {
    var failures = 0
    func check(_ what: String, _ holds: Bool) {
      print((holds ? "ok    " : "FAIL  ") + what)
      if !holds { failures += 1 }
    }

    let readySkip = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "1",
      "pref_fps": "0",
      "pref_mod": "cpma",
      "mods_list": "baseq3:Quake III Arena|missionpack:Team Arena|cpma:CPMA",
      "pref_debug_logging": "1",
    ]
    let legacy250Skip = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "250",
      "pref_mod": "baseq3",
      "mods_list": "baseq3:Quake III Arena",
      "pref_debug_logging": "0",
    ]
    let readyNoSkip = [
      "ready": "1",
      "pref_skip_launcher": "0",
      "pref_metal_hud": "1",
      "pref_fps": "125",
      "pref_mod": "baseq3",
      "mods_list": "baseq3:Quake III Arena",
      "pref_debug_logging": "0",
    ]
    let missingDataSkip = [
      "ready": "0",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "125",
      "pref_mod": "baseq3",
      "mods_list": "baseq3:Quake III Arena",
      "pref_debug_logging": "0",
    ]
    let uninstalledModSkip = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "0",
      "pref_mod": "deleted_mod",
      "mods_list": "baseq3:Quake III Arena",
      "pref_debug_logging": "0",
    ]

    check("skip_launcher=0 shows window",
          Q3NativeFastPath.evaluate(status: readyNoSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "skip_launcher disabled"))
    check("missing game files shows window even when skip_launcher=1",
          Q3NativeFastPath.evaluate(status: missingDataSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "game files not ready"))
    check("Option held overrides skip_launcher=1",
          Q3NativeFastPath.evaluate(status: readySkip, optionHeld: true, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "option held"))
    check("pending update overrides skip_launcher=1",
          Q3NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: true, launchedByAppLauncher: true) == .showWindow(reason: "update pending"))
    check("standalone launch without launcher shows window",
          Q3NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: false) == .showWindow(reason: "not launched by launcher"))
    check("skip_launcher=1 with ready files hands over with saved HUD, uncapped fps, cpma mod, and debug logging",
          Q3NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: true, frameCap: .uncapped, mod: "cpma", debugLogging: true))
    check("skip_launcher=1 clamps legacy pref_fps=250 to 125",
          Q3NativeFastPath.evaluate(status: legacy250Skip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: false, frameCap: .fps125, mod: "baseq3", debugLogging: false))
    check("skip_launcher=1 falls back to baseq3 when saved mod is no longer installed",
          Q3NativeFastPath.evaluate(status: uninstalledModSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: false, frameCap: .uncapped, mod: "baseq3", debugLogging: false))
    check("Q3 profile retains displayName, gameID, and releasePrefix",
          Q3NativeBundleMetadata.profile.displayName == "Quake III Arena" &&
            Q3NativeBundleMetadata.profile.gameID == "quake3" &&
            Q3NativeBundleMetadata.profile.releasePrefix == "quake3-v")
    check("proDefaultsApplied reflects saved backend state",
          !Q3NativeOnboardingModel(status: [:]).proDefaultsApplied &&
            Q3NativeOnboardingModel(status: ["pro_defaults_applied": "1"]).proDefaultsApplied)

    let cpmaProbeDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("q3n-cpma-hud-\(ProcessInfo.processInfo.processIdentifier)")
    let cpmaHUDDir = cpmaProbeDir.appendingPathComponent("cpma/hud")
    try? FileManager.default.removeItem(at: cpmaProbeDir)
    try? FileManager.default.createDirectory(at: cpmaHUDDir, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: cpmaHUDDir.appendingPathComponent("q3mac4k.cfg").path, contents: Data("!DEFAULT {}\n".utf8))
    check("launchArguments seeds +set ch_file q3mac4k for first-run CPMA when q3mac4k.cfg exists and cpma/q3config.cfg is absent",
          Q3NativeOnboardingModel.launchArguments(frameCap: .fps125, mod: "cpma", debugLogging: false, homeDir: cpmaProbeDir.path) == "+set com_maxfps 125 +set fs_game cpma +set ch_file q3mac4k")
    FileManager.default.createFile(atPath: cpmaProbeDir.appendingPathComponent("cpma/q3config.cfg").path, contents: Data("seta ch_file \"custom\"\n".utf8))
    check("launchArguments omits +set ch_file q3mac4k once cpma/q3config.cfg exists",
          Q3NativeOnboardingModel.launchArguments(frameCap: .fps125, mod: "cpma", debugLogging: false, homeDir: cpmaProbeDir.path) == "+set com_maxfps 125 +set fs_game cpma")
    try? FileManager.default.removeItem(at: cpmaProbeDir)

    let env = ProcessInfo.processInfo.environment
    if failures == 0, env["FIRSTSTART_SKIP_EXEC"] == "1" {
      let optionHeld = env["FIRSTSTART_OPTION_HELD"] == "1"
      let updatePending = env["FIRSTSTART_UPDATE_PENDING"] == "1"
      let expectNoExec = optionHeld || updatePending || env["FIRSTSTART_EXPECT_NO_EXEC"] == "1"
      fflush(stdout)
      Q3NativeFastPath.tryImmediateHandover(optionHeld: optionHeld, updatePending: updatePending)
      if expectNoExec {
        print("ok    fast-path did not exec when guarded")
        exit(0)
      }
      print("FAIL  fast-path did not exec launcher")
      exit(3)
    }

    print(failures == 0 ? "q3-native skip-launcher: all hold" : "q3-native skip-launcher: \(failures) FAILED")
    exit(failures == 0 ? 0 : 5)
  }

  private static func writeZip(_ url: URL, size: Int64, withEOCD: Bool) {
    FileManager.default.createFile(atPath: url.path, contents: Data([0x50, 0x4B, 0x03, 0x04]))
    if let fh = try? FileHandle(forWritingTo: url) {
      try? fh.truncate(atOffset: UInt64(size))
      if withEOCD, size >= 22 {
        try? fh.seek(toOffset: UInt64(size - 22))
        var eocd = Data(repeating: 0, count: 22)
        eocd[0] = 0x50; eocd[1] = 0x4B; eocd[2] = 0x05; eocd[3] = 0x06
        try? fh.write(contentsOf: eocd)
      }
      try? fh.close()
    }
  }

  private static func wait(_ seconds: TimeInterval, until done: () -> Bool) -> Bool {
    let limit = Date().addingTimeInterval(seconds)
    while !done() {
      if Date() > limit { return false }
      RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    return true
  }
}
