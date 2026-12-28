import AppKit
import CoreGraphics
import SwiftUI

@MainActor
enum Q1NativeSetup {
  static func config() -> (gameID: String, script: URL?) {
    let resources = Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
    let conf = (try? String(contentsOf: resources.appendingPathComponent("first-start.conf"), encoding: .utf8)).map(Backend.values) ?? [:]
    let environment = ProcessInfo.processInfo.environment
    let gameID = environment["FIRSTSTART_GAME"] ?? conf["game"] ?? Q1NativeArt.gameID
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

  static func model() -> Q1NativeOnboardingModel {
    let cfg = config()
    let model = Q1NativeOnboardingModel(script: cfg.script)
    if cfg.script == nil {
      model.problem = "This copy of \(Q1NativeArt.name) is missing its setup configuration and cannot import files."
    }
    return model
  }
}

final class Q1NativeDelegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct Q1NativeApp: App {
  @NSApplicationDelegateAdaptor(Q1NativeDelegate.self) private var delegate
  @StateObject private var model = Q1NativeSetup.model()

  var body: some Scene {
    Window(Q1NativeArt.name, id: "first-start") {
      Q1NativeOnboardingWindow(model: model)
        .launcherWindow()
        .containerBackground(LauncherProfile.q1.palette.base, for: .window)
        .preferredColorScheme(.dark)
        .onAppear {
          model.start()
          Q1NativeUpdates.windowOpened()
        }
        .onChange(of: model.loaded) { _, loaded in
          guard loaded, let ready = ProcessInfo.processInfo.environment["FIRSTSTART_READY"] else { return }
          FileManager.default.createFile(atPath: ready, contents: nil)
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
        Button("Check for Updates…") { Q1NativeUpdates.checkNow() }
          .disabled(!Q1NativeUpdates.hasFeed)
        Divider()
        Button("Open Config Folder") {
          model.openConfigFolder()
        }
        .disabled(model.homeConfigDir == nil)
        Button(model.collectingLogs ? "Collecting Logs…" : "Collect Logs…") {
          model.collectLogs()
        }
        .disabled(model.collectingLogs)
      }
    }
  }
}

@MainActor
enum Q1NativeFastPath {
  enum Decision: Equatable, Sendable {
    case showWindow(reason: String)
    case handover(Q1NativeLaunchPlan)
  }

  static func optionKeyHeld() -> Bool {
    CGEventSource.flagsState(.hidSystemState).contains(.maskAlternate)
  }

  static var updatePromptPending: Bool {
    Q1NativeUpdates.broughtForAnUpdate ||
      (Q1NativeUpdates.marker.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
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
    let plan = Q1NativeLaunchPlan(status: status)
    guard plan.canStart(with: status) else { return .showWindow(reason: "game files not ready") }
    guard status["pref_skip_launcher"] == "1" else { return .showWindow(reason: "skip_launcher disabled") }
    return .handover(plan)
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

  static func playerDirectory(in environment: [String: String]) -> String? {
    let shared = environment["QOM_SHARED"] == "1" || !(environment["QOM_ROOT"] ?? "").isEmpty
    let keys = shared ? ["QOM_GAME_DIR", "Q1M_DIR"] : ["QOM_GAME_DIR", "Q1M_DIR", "Q1M_WORK"]
    for key in keys {
      if let value = environment[key], !value.isEmpty {
        return value
      }
    }
    return nil
  }

  static func isSkipLauncherEnabled(script: URL, environment: [String: String]) -> Bool {
    if let playerDir = playerDirectory(in: environment) {
      let prefsURL = URL(fileURLWithPath: playerDir).appendingPathComponent("prefs.conf")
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
    let status = Backend.values(result.output)
    guard Q1NativeLaunchPlan(status: status).game != .quakeWorld else { return status }
    let single = runScriptSync(script: script, arguments: ["sp", "status"], environment: environment)
    return status.merging(single.code == 0 ? Backend.values(single.output).filter { $0.key.hasPrefix("sp_") } : [:]) { $1 }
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
    guard let resolvedScript = script ?? Q1NativeSetup.config().script else { return }
    guard isSkipLauncherEnabled(script: resolvedScript, environment: resolvedEnvironment) else { return }
    let status = readStatusSync(script: resolvedScript, environment: resolvedEnvironment)
    guard case let .handover(plan) = evaluate(
      status: status,
      optionHeld: resolvedOptionHeld,
      updatePending: resolvedUpdatePending,
      launchedByAppLauncher: resolvedLaunched
    ) else {
      return
    }
    plan.start(environment: resolvedEnvironment)
  }
}

@main
enum Q1NativeMain {
  @MainActor static func main() {
    let arguments = CommandLine.arguments
    if let i = arguments.firstIndex(of: "--render"), i + 1 < arguments.count {
      Q1NativeRender.run(into: URL(fileURLWithPath: arguments[i + 1]))
    } else if let i = arguments.firstIndex(of: "--render-legal"), i + 1 < arguments.count {
      Q1NativeRender.legal(into: URL(fileURLWithPath: arguments[i + 1]))
    } else if let i = arguments.firstIndex(of: "--drive"), i + 1 < arguments.count {
      Q1NativeDrive.run(mode: arguments[i + 1])
    } else if arguments.contains("--test-handover") {
      Q1NativeDrive.run(mode: "skip-launcher")
    } else if arguments.contains("--check-updates") {
      Q1NativeUpdates.check()
    } else {
      Q1NativeFastPath.tryImmediateHandover()
      Kit.registerFonts()
      Q1NativeApp.main()
    }
  }
}

@MainActor
enum Q1NativeRender {
  private static func prepare(_ folder: URL) {
    NSApplication.shared.setActivationPolicy(.prohibited)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard Kit.registerFonts() else { fail("the display face (\(Kit.displayFont)) is not in \(Kit.resources.path)/Fonts") }
  }

  private static func write(_ view: Q1NativeOnboardingWindow, to file: URL) {
    KitPicture.write(
      view.frame(
        width: LauncherShellMetrics.referenceWidth,
        height: LauncherShellMetrics.referenceHeight
      ),
      background: LauncherProfile.q1.palette.base,
      to: file
    )
  }

  static func legal(into folder: URL) {
    prepare(folder)
    let model = Q1NativeOnboardingModel(
      status: ["ready": "1", "source": "depot"], choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot
    )
    func draw(_ name: String, _ navigation: LauncherNavigationState) {
      write(Q1NativeOnboardingWindow(model: model, navigation: navigation), to: folder.appendingPathComponent("\(name).png"))
    }
    draw("engines", LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "game"))
    draw("notices", LauncherNavigationState(activeDrawer: .legal))
    Q1NativeBundleMetadata.engineVersions.forEach { print("engine \($0)") }
    for notice in Q1NativeBundleMetadata.legalModel.notices {
      draw("notice-\(notice.id)", LauncherNavigationState(activeDrawer: .legal, selectedLicenseID: notice.id))
      print("notice \(notice.body)")
    }
  }

  static func run(into folder: URL) {
    prepare(folder)

    let q1Game = "~/Library/Application Support/Quakes on Mac/games/quake-metal/game"
    let homeCfg = "\(q1Game)/ezquake/configs"
    let depotDir = "~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2310/depot_2311"
    let steamCommonDir = "~/Library/Application Support/Steam/steamapps/common/Quake"

    let empty = [
      "ready": "0",
      "source": "",
      "data": "",
      "data_kind": "unknown",
      "depot": "absent",
      "depot_state": "absent",
      "depot_dir": depotDir,
      "depot_paks": "0",
      "depot_bytes": "0",
      "depot_message": "",
      "steam": "absent",
      "steam_app": "running",
      "folder_state": "none",
      "free": "absent",
      "free_message": "",
      "home_config_present": "no",
      "home_config_dir": homeCfg,
      "pref_fps": "308",
      "pref_metal_hud": "0",
      "pref_skip_launcher": "0",
      "pref_debug_logging": "0",
      "busy": "",
    ]

    let readyDepot = empty.merging([
      "ready": "1",
      "source": "depot",
      "data": q1Game,
      "data_kind": "full",
      "in_use_path": depotDir,
      "in_use_label": "Steam (macOS)",
      "depot": "found",
      "depot_state": "found",
      "depot_paks": "2",
      "free": "ready",
    ]) { $1 }

    let steamFoundWithConfig = empty.merging([
      "steam": "found",
      "steam_dir": steamCommonDir,
      "detected_config_dir": "~/Library/Application Support/Quakes on Mac/games/quake/nquake/ezquake/configs",
      "detected_config_label": "Quakes on Mac (Quake)",
      "detected_config_count": "2",
    ]) { $1 }

    let readyDebugAndConfig = readyDepot.merging([
      "home_config_present": "yes",
      "imported_config_from": "~/Library/Application Support/Quakes on Mac/games/quake/nquake/ezquake/configs",
      "detected_config_dir": "~/Library/Application Support/Quakes on Mac/games/quake/nquake/ezquake/configs",
      "detected_config_label": "Quakes on Mac (Quake)",
      "detected_config_count": "2",
      "pref_fps": "231",
      "pref_metal_hud": "1",
      "pref_skip_launcher": "1",
      "pref_debug_logging": "1",
    ]) { $1 }

    let readyFree = empty.merging([
      "ready": "1",
      "source": "free",
      "data": q1Game,
      "data_kind": "free",
      "in_use_path": q1Game,
      "in_use_label": "nQuake Shareware (Free)",
      "free": "ready",
    ]) { $1 }

    let watchingSnap = Q1NativeDepotSnapshot(
      depotExists: true,
      totalBytes: 24_500_000,
      hasTempFiles: false,
      stable: false,
      packs: [.verified, .incomplete]
    )

    let readySnap = Q1NativeDepotSnapshot(
      depotExists: true,
      totalBytes: 52_600_000,
      hasTempFiles: false,
      stable: true,
      packs: [.verified, .verified]
    )

    let samplePatchNotes = LauncherReleasesModel(
      state: .loaded(entries: [
        LauncherReleaseEntry(
          id: "quake1-v1.0.1",
          tagName: "quake1-v1.0.1",
          version: "1.0.1",
          title: "Quake 1.0.1",
          badge: .available,
          url: LauncherProfile.q1.releasesFallbackURL,
          blocks: LauncherReleaseMarkdownParser.parse(
            "- Find Discord servers and community sites in Social.\n- See your FPS cap and active config before you launch Quake.\n- Read patch notes before installing an update."
          )
        ),
        LauncherReleaseEntry(
          id: "quake1-v1.0.0",
          tagName: "quake1-v1.0.0",
          version: "1.0.0",
          title: "Quake 1.0.0",
          badge: .installed,
          url: LauncherProfile.q1.releasesFallbackURL,
          blocks: LauncherReleaseMarkdownParser.parse(
            "- Import Quake from Steam or an existing folder.\n- Download Episode One with nQuake Free.\n- Run ezQuake 3.6.9 natively on Apple silicon.\n- Set the frame cap to 154, 231, 308 FPS or Uncapped."
          )
        ),
      ]),
      installedVersion: "1.0.0",
      offeredVersion: "1.0.1",
      githubURL: LauncherProfile.q1.releasesFallbackURL
    )

    typealias M = Q1NativeOnboardingModel
    let readyModel = M(status: readyDepot, choice: .depot, phase: .choices, steamApp: .running, autoCloned: true, openedOn: .depot)
    let readyConfigModel = M(status: readyDebugAndConfig, choice: .depot, phase: .choices, steamApp: .running, configNotice: "Applied", openedOn: .depot)

    let states: [(String, Q1NativeOnboardingWindow)] = [
      ("q1n-1-first-launch-depot", Q1NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
      ("q1n-2-depot-guide-watching", Q1NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .depotGuide, steamApp: .running, depotSnapshot: watchingSnap, copiedFeedback: true)
      )),
      ("q1n-3-depot-guide-copying", Q1NativeOnboardingWindow(
        model: M(status: empty.merging(["import_bytes": "35999751", "import_total": "52940811"]) { $1 }, choice: .depot, phase: .depotGuide, steamApp: .running, depotSnapshot: readySnap, using: true)
      )),
      ("q1n-4-ready-depot", Q1NativeOnboardingWindow(model: readyModel)),
      ("q1n-5-ready-free", Q1NativeOnboardingWindow(
        model: M(status: readyFree, choice: .free, phase: .choices, steamApp: .running, openedOn: .free)
      )),
      ("q1n-6-steam-library-and-config", Q1NativeOnboardingWindow(
        model: M(status: steamFoundWithConfig, choice: .steam, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
      ("q1n-7-folder-missing-pak", Q1NativeOnboardingWindow(
        model: M(status: empty.merging(["folder": "~/Downloads", "folder_state": "missing", "folder_message": "No pak1.pak in that folder."]) { $1 }, choice: .folder, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
      ("q1n-8-first-launch-steam-absent", Q1NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .choices, steamApp: .absent),
        setupStep: .steamAction
      )),
      ("q1n-9-launch-options-debug-and-config", Q1NativeOnboardingWindow(
        model: readyConfigModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "graphics")
      )),
      ("q1n-10-welcome", Q1NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .choices, steamApp: .running),
        setupStep: .welcome
      )),
      ("q1n-11-settings-config", Q1NativeOnboardingWindow(
        model: M(status: readyDepot.merging([
          "detected_config_dir": "~/Library/Application Support/Quakes on Mac/games/quake/nquake/ezquake/configs",
          "detected_config_label": "Quakes on Mac (Quake)",
          "detected_config_count": "2",
        ]) { $1 }, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot),
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "config")
      )),
      ("q1n-12-settings-game", Q1NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "game")
      )),
      ("q1n-13-settings-updates", Q1NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "updates")
      )),
      ("q1n-14-settings-recovery", Q1NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "recovery")
      )),
      ("q1n-15-social", Q1NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .social)
      )),
      ("q1n-16-legal", Q1NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .legal)
      )),
      ("q1n-17-license-reader", Q1NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .legal, selectedLicenseID: "gpl2")
      )),
      ("q1n-18-update-available", Q1NativeOnboardingWindow(
        model: readyModel,
        offerVersion: "1.0.1",
        releases: samplePatchNotes
      )),
      ("q1n-19-patch-notes", Q1NativeOnboardingWindow(
        model: readyModel,
        navigation: LauncherNavigationState(activeDrawer: .patchNotes),
        offerVersion: "1.0.1",
        releases: samplePatchNotes
      )),
      ("q1n-20-folder-verified", Q1NativeOnboardingWindow(
        model: M(status: empty.merging(["folder": "~/Games/Quake/id1/pak1.pak", "folder_state": "ok", "folder_message": "pak1.pak found."]) { $1 }, choice: .folder, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
    ]

    let singleSteam = readyDepot.merging([
      "sp_schema": "1",
      "sp_rerelease_ready": "1",
      "sp_rerelease_source": "depot",
      "sp_rerelease_dir": "\(depotDir)/rerelease",
      "sp_rerelease_id1": "ok",
      "sp_rerelease_kpf": "ok",
      "sp_rerelease_hipnotic": "ok",
      "sp_classic_ready": "1",
      "sp_classic_source": "depot",
      "sp_classic_dir": depotDir,
      "sp_classic_id1": "ok",
      "sp_available": "classic/id1,rerelease/id1,rerelease/hipnotic",
      "pref_game": "rerelease/hipnotic",
    ]) { $1 }
    let singleReady = singleSteam.merging([
      "sp_installed": "classic/id1,rerelease/id1,rerelease/hipnotic,rerelease/mg1",
      "sp_rerelease_mods": "ad_v1_81:local,copper:downloaded",
    ]) { $1 }
    let noSingle = empty.merging(["sp_schema": "1", "pref_game": "rerelease/mg3"]) { $1 }
    func single(_ base: [String: String], _ changes: [String: String] = [:]) -> [String: String] { base.merging(changes) { $1 } }
    let singleReadyModel = M(status: singleReady)
    let picked = "~/Games/Quake"
    let campaignMenu = LauncherNavigationState()
    campaignMenu.settingsMenuID = "campaign"
    let singleStates: [(String, Q1NativeOnboardingWindow)] = [
      ("q1n-21-single-ready", Q1NativeOnboardingWindow(model: singleReadyModel)),
      ("q1n-22-single-both-editions", Q1NativeOnboardingWindow(model: M(status: single(singleReady, ["pref_game": "classic/id1"])))),
      ("q1n-23-single-import-found", Q1NativeOnboardingWindow(model: M(status: singleSteam))),
      ("q1n-24-single-late-expansion", Q1NativeOnboardingWindow(model: M(status: single(singleSteam, [
        "sp_installed": "rerelease/id1", "sp_rerelease_mg1": "ok", "sp_available": "rerelease/id1,rerelease/mg1", "pref_game": "rerelease/mg1",
      ])))),
      ("q1n-25-single-missing", Q1NativeOnboardingWindow(model: M(status: noSingle))),
      ("q1n-26-single-damaged", Q1NativeOnboardingWindow(model: M(status: single(singleReady, [
        "sp_rerelease_rogue": "truncated", "pref_game": "rerelease/rogue",
      ])))),
      ("q1n-27-single-changed-import", Q1NativeOnboardingWindow(model: M(status: single(noSingle, [
        "sp_problem": "installed/rerelease/mg3/pak0.pak:missing",
      ])))),
      ("q1n-28-single-mod", Q1NativeOnboardingWindow(model: M(status: single(singleReady, ["pref_game": "rerelease/copper"])))),
      ("q1n-29-single-long-mod", Q1NativeOnboardingWindow(model: M(status: single(singleReady, [
        "sp_rerelease_mods": "\(String(repeating: "long-mod-name-", count: 4))v1.2.34:local",
        "pref_game": "rerelease/\(String(repeating: "long-mod-name-", count: 4))v1.2.34",
      ])))),
      ("q1n-30-single-lost-mod", Q1NativeOnboardingWindow(model: M(status: single(singleReady, ["pref_game": "rerelease/gone-mod"])))),
      ("q1n-31-single-unchecked", Q1NativeOnboardingWindow(model: M(status: single(empty, ["pref_game": "classic/id1"])))),
      ("q1n-32-single-direct-window", Q1NativeOnboardingWindow(model: M(
        status: singleReady,
        problem: "This window was opened by itself, not by \(Q1NativeArt.name): there is no game to start from here."
      ))),
      ("q1n-33-single-files-steam", Q1NativeOnboardingWindow(model: M(status: noSingle, choice: .depot), setupStep: .chooseSource)),
      ("q1n-34-single-files-steam-found", Q1NativeOnboardingWindow(model: M(status: singleSteam, choice: .depot), setupStep: .chooseSource)),
      ("q1n-35-single-files-folder", Q1NativeOnboardingWindow(model: M(status: noSingle, choice: .folder), setupStep: .chooseSource)),
      ("q1n-36-single-files-folder-found", Q1NativeOnboardingWindow(
        model: M(status: single(noSingle, ["pref_game": "rerelease/hipnotic"]), choice: .folder, singleProbe: Q1NativeSinglePlayer(status: single(singleSteam, [
          "sp_rerelease_source": "folder", "sp_rerelease_dir": picked,
        ]), folder: picked)),
        setupStep: .chooseSource
      )),
      ("q1n-37-single-files-folder-missing", Q1NativeOnboardingWindow(
        model: M(status: noSingle, choice: .folder, singleProbe: Q1NativeSinglePlayer(status: noSingle, folder: picked)),
        setupStep: .chooseSource
      )),
      ("q1n-38-single-files-folder-checking", Q1NativeOnboardingWindow(
        model: M(status: noSingle, choice: .folder, probingSingle: true),
        setupStep: .chooseSource
      )),
      ("q1n-39-single-guide", Q1NativeOnboardingWindow(model: M(status: noSingle, choice: .depot, phase: .depotGuide))),
      ("q1n-40-single-guide-downloading", Q1NativeOnboardingWindow(model: M(
        status: single(noSingle, ["sp_rerelease_id1": "ok", "sp_rerelease_kpf": "ok", "sp_rerelease_mg3": "growing", "sp_problem": "rerelease/mg3/pak0.pak:growing"]),
        choice: .depot, phase: .depotGuide
      ))),
      ("q1n-41-single-guide-failed", Q1NativeOnboardingWindow(model: M(
        status: singleSteam, choice: .depot, phase: .depotGuide, problem: "Lock: No space left on device."
      ))),
      ("q1n-42-single-importing", Q1NativeOnboardingWindow(model: M(
        status: single(singleSteam, ["sp_busy": "import", "sp_import_bytes": "734003200", "sp_import_total": "1468006400"]),
        importingSingle: true
      ))),
      ("q1n-43-single-importing-elsewhere", Q1NativeOnboardingWindow(model: M(status: single(singleSteam, ["sp_busy": "import"])))),
      ("q1n-44-starting", Q1NativeOnboardingWindow(model: M(status: singleReady, starting: true))),
      ("q1n-45-settings-game-single", Q1NativeOnboardingWindow(
        model: singleReadyModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "game")
      )),
      ("q1n-46-single-update-available", Q1NativeOnboardingWindow(
        model: singleReadyModel,
        offerVersion: "1.0.1",
        releases: samplePatchNotes
      )),
      ("q1n-47-single-add-files", Q1NativeOnboardingWindow(
        model: M(status: single(singleSteam, ["sp_installed": "rerelease/id1", "pref_game": "rerelease/id1"]), choice: .depot),
        setupStep: .chooseSource
      )),
      ("q1n-49-single-add-other-edition", Q1NativeOnboardingWindow(
        model: M(status: single(singleSteam, ["sp_installed": "rerelease/id1,rerelease/hipnotic"]), choice: .depot),
        setupStep: .chooseSource
      )),
      ("q1n-48-single-add-files-nothing-new", Q1NativeOnboardingWindow(
        model: M(status: singleReady, choice: .folder, singleProbe: Q1NativeSinglePlayer(status: singleReady, folder: picked)),
        setupStep: .chooseSource
      )),
      ("q1n-50-single-campaign-menu", Q1NativeOnboardingWindow(model: singleReadyModel, navigation: campaignMenu)),
    ]

    for (name, view) in states + singleStates {
      write(view, to: folder.appendingPathComponent("\(name).png"))
    }
    print("rendered \(states.count + singleStates.count) pictures into \(folder.path)")
  }

  private static func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("FirstStart: \(message)\n".utf8))
    exit(1)
  }
}

@MainActor
enum Q1NativeDrive {
  @MainActor
  private final class DriveState {
    var copied: [String] = []
    var openedURLs: [String] = []
    var openedSteamCount = 0
    var steamFailed: (@MainActor (String) -> Void)?
    var activatedCount = 0
    var steamState: Q1NativeOnboardingModel.SteamAppState = .running
    var looked = false
    var revealed: [String] = []
    var importDone = false
    var importOK = false
    var defaultsDone = false
    var defaultsOK = false
    var alertZip: String?
    var alertProblem: String?
    var alertCount = 0
    var collectDone = false
  }

  static func run(mode: String) -> Never {
    NSApplication.shared.setActivationPolicy(.prohibited)
    if mode == "skip-launcher" {
      runSkipLauncher()
    }

    let model = Q1NativeSetup.model()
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
      let id1 = depot.appendingPathComponent("Id1")
      state.steamState = .running
      model.refreshSteamApp()

      model.startSteamDepotGuide()
      check("guide transitions to depotGuide", model.phase == .depotGuide)
      check("copied download_depot 2310 2311 command", state.copied == [Q1NativeArt.depotCommand] && model.copiedFeedback)
      check("opened steam://open/console", state.openedURLs == [Q1NativeArt.steamConsoleURL.absoluteString])

      check("absent depot waits", model.depotSnapshot.packRows.allSatisfy { $0.statusText == "Waiting" })
      try? FileManager.default.createDirectory(at: id1, withIntermediateDirectories: true)
      let lastPack = id1.appendingPathComponent("PAK1.PAK")
      try? Data().write(to: lastPack)
      check("empty file is downloading", wait(2, until: {
        model.depotSnapshot.packRows.last?.statusText == "Downloading"
      }))
      try? FileManager.default.removeItem(at: lastPack)
      writePack(id1.appendingPathComponent("PAK0.PAK"), entries: ["maps/start.bsp"])
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check("partial depot has no failed rows", !model.depotSnapshot.packRows.contains { $0.state == .failed })
      check("partial depot (only pak0.pak) does not trigger import", !model.autoCloned && !model.using && model.phase == .depotGuide)

      writeBadPack(lastPack, badKind: .magic)
      check("newly written pack waits for stability", wait(2, until: {
        model.depotSnapshot.packs.last == .invalid && model.depotSnapshot.packRows.last?.statusText == "Downloading"
      }))
      check("unchanged corrupt pack fails validation", wait(3, until: {
        model.depotSnapshot.packRows.last?.statusText == "Invalid"
      }))
      let downloadingURL = id1.appendingPathComponent("PAK1.PAK.downloading")
      FileManager.default.createFile(atPath: downloadingURL.path, contents: Data([1, 2, 3, 4]))
      check("temporary file suppresses failure", wait(2, until: {
        model.depotSnapshot.hasTempFiles && model.depotSnapshot.packRows.last?.statusText == "Downloading"
      }))
      try? FileManager.default.removeItem(at: downloadingURL)
      check("bad PACK magic on pak1.pak does not trigger import", !model.autoCloned && !model.using && model.phase == .depotGuide)

      writeBadPack(id1.appendingPathComponent("PAK1.PAK"), badKind: .truncated)
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check("truncated pack is still downloading", model.depotSnapshot.packRows.last?.statusText == "Downloading")
      check("truncated PACK header on pak1.pak does not trigger import", !model.autoCloned && !model.using && model.phase == .depotGuide)

      writePack(id1.appendingPathComponent("PAK1.PAK"), entries: ["maps/dm9.bsp"])
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check("pak1.pak missing maps/e2m1.bsp does not trigger import", !model.autoCloned && !model.using && model.phase == .depotGuide)

      writePack(id1.appendingPathComponent("PAK1.PAK"), entries: ["maps/e2m1.bsp"])
      FileManager.default.createFile(atPath: downloadingURL.path, contents: Data([1, 2, 3, 4]))
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check("Id1/.downloading temp file blocks import", !model.autoCloned && !model.using && model.phase == .depotGuide)
      check("activateWindow not called while waiting in depotGuide", state.activatedCount == 0)

      let start = ProcessInfo.processInfo.systemUptime
      try? FileManager.default.removeItem(at: downloadingURL)
      let attempted = wait(5, until: { model.using || model.problem != nil || model.autoCloned })
      check("depot stable for 1.0s before import", attempted && ProcessInfo.processInfo.systemUptime - start >= 1)
      let failed = wait(5, until: { model.problem != nil })
      check("failed import stays in guide", failed && model.phase == .depotGuide)
      writePack(id1.appendingPathComponent("PAK1.PAK"), entries: ["maps/e2m1.bsp", "maps/e2m2.bsp"])
      let cloned = wait(15, until: { model.autoCloned && model.readyOn == .depot && model.phase == .choices })
      check("live watcher auto-imports once case-insensitive Id1/PAK0.PAK + PAK1.PAK stabilize", cloned)
      check("activateWindow called once when depot auto-import returns to choices", state.activatedCount == 1)
      check("no problem reported after auto-import", model.problem == nil)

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
      check("openGetSteam opens Steam download URL", state.openedURLs.last == Q1NativeArt.getSteamURL.absoluteString)

      print(failures == 0 ? "q1-native watch: all hold" : "q1-native watch: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "single" {
      guard let game = Q1NativeGame(ProcessInfo.processInfo.environment["FIRSTSTART_PICK"] ?? "") else {
        print("not handed over: FIRSTSTART_PICK names no game")
        exit(64)
      }
      model.choose(game)
      model.setMetalHUD(!model.metalHUD)
      guard model.singleReady else {
        print("not handed over: \(model.single.summary(of: model.singleGame))")
        exit(4)
      }
      guard model.hasPendingPrefsSave else {
        print("FAIL: no pending prefs save to drain")
        exit(5)
      }
      model.play()
      _ = wait(30, until: { model.problem != nil })
      print("not handed over: \(model.problem ?? "nothing happened in 30 s")")
      exit(3)
    }

    if mode == "single-import" {
      runSingleImport(model, state)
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

    if mode == "free" {
      model.select(.free)
      guard model.canPlaySelected else {
        print("not handed over: Play is not available with free shareware")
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
      let wantFPS = Q1NativeFrameCap(rawValue: env["FIRSTSTART_FPS"] ?? "231") ?? .fps231
      let wantDebug = (env["FIRSTSTART_DEBUG_LOGGING"] ?? "0") == "1"
      guard !model.homeConfigPresent else {
        print("FAIL: config was unexpectedly present before launch")
        exit(5)
      }
      model.setMetalHUD(wantHUD)
      model.setFrameCap(wantFPS)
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
      guard wait(15, until: {
        model.status["pref_metal_hud"] == expectedHUD &&
          model.status["pref_fps"] == wantFPS.rawValue &&
          model.status["pref_debug_logging"] == expectedDebug
      }) else {
        print("FAIL: refreshed status did not reflect saved prefs")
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

      print(failures == 0 ? "q1-native config-import: all hold" : "q1-native config-import: \(failures) FAILED")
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
      print(failures == 0 ? "q1-native collect-logs: all hold" : "q1-native collect-logs: \(failures) FAILED")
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

    print("q1-native drive mode is watch, folder, free, play, single, single-import, launch-options, config-import, collect-logs, or skip-launcher")
    exit(64)
  }

  private static func runSingleImport(_ model: Q1NativeOnboardingModel, _ state: DriveState) -> Never {
    var failures = 0
    func check(_ what: String, _ holds: Bool) {
      print((holds ? "ok    " : "FAIL  ") + what)
      if !holds { failures += 1 }
    }
    let environment = ProcessInfo.processInfo.environment
    let hold = environment["FIRSTSTART_HOLD"] ?? ""
    let quake = Q1NativeGame.single(.rerelease, "id1")
    let expansion = Q1NativeGame.single(.rerelease, "hipnotic")

    check("QuakeWorld stays the default", model.game == .quakeWorld)
    model.chooseSinglePlayer()
    check("Single Player starts with a game it can import", model.singleGame == quake && !model.singleReady && model.singleImportArguments != nil)

    model.play()
    check("Import & Play shows the import", model.importingSingle)
    _ = wait(5, until: { FileManager.default.fileExists(atPath: hold + ".held") })
    model.cancelSingleImport()
    check("canceling ends the import without an error", wait(15, until: { !model.importingSingle }) && model.problem == nil)
    check("a canceled import installs nothing and can be repeated", model.single.installed.isEmpty && model.singleImportArguments != nil)
    try? FileManager.default.removeItem(atPath: hold)

    model.importSingle(thenPlay: false)
    check("import installs both editions", wait(30, until: { !model.importingSingle }) && model.problem == nil &&
      model.single.installed == [quake, .single(.classic, "id1")])

    model.choose(.single(.classic, "hipnotic"))
    check("an expansion that is not there offers recovery", !model.singleReady && model.singleImportArguments == nil &&
      model.single.summary(of: model.singleGame).contains("not imported yet"))
    model.startSteamDepotGuide()
    let late = model.depotURL.appendingPathComponent("rerelease/hipnotic")
    try? FileManager.default.createDirectory(at: late, withIntermediateDirectories: true)
    writePack(late.appendingPathComponent("pak0.pak"), entries: ["maps/hip1m1.bsp"])
    check("a late expansion waits until it is complete", wait(4, until: { model.single.isDownloading }) && !model.importingSingle)
    check("the guide imports a late expansion and returns", wait(20, until: { model.phase == .choices }) &&
      model.singleGame == expansion && model.singleReady && state.activatedCount == 1)

    let mod = Q1NativeGame.single(.rerelease, "My-Mod-1.8")
    model.addMod(from: environment["FIRSTSTART_MOD"] ?? "")
    check("a mod folder with spaces is added and chosen", wait(15, until: { !model.importingSingle }) && model.singleGame == mod && model.singleReady)

    let folder = environment["FIRSTSTART_FOLDER"] ?? ""
    let added = Q1NativeGame.single(.rerelease, "mg1")
    model.probeSingle(folder)
    check("a chosen folder is checked before import", model.probingSingle && model.singleImportArguments == nil &&
      wait(10, until: { !model.probingSingle }))
    check("files added next to an installed game are offered", model.singleReady && model.singleImport == added &&
      model.singleImportArguments == ["sp", "import", "folder", folder])
    model.dropSingleProbe()
    check("leaving the folder goes back to the Steam files", model.singleImport == nil && model.single.source(of: .rerelease) == "depot")
    model.probeSingle(folder)
    _ = wait(10, until: { !model.probingSingle })
    model.importSingle(thenPlay: false)
    check("importing a folder chooses the new game and keeps the others", wait(30, until: { !model.importingSingle }) && model.singleGame == added && model.singleReady &&
      model.single.installed.isSuperset(of: [quake, expansion, mod]))

    model.choose(.single(.rerelease, "gone-mod"))
    model.play()
    check("a mod that is gone does not start", !model.singleReady && !model.starting && !model.importingSingle)
    model.choose(expansion)
    check("choices are saved", wait(10, until: { !model.hasPendingPrefsSave }) && model.prefsProblem == nil)
    print(failures == 0 ? "q1-native single-import: all hold" : "q1-native single-import: \(failures) FAILED")
    exit(failures == 0 ? 0 : 5)
  }

  private static func runSkipLauncher() -> Never {
    var failures = 0
    func check(_ what: String, _ holds: Bool) {
      print((holds ? "ok    " : "FAIL  ") + what)
      if !holds { failures += 1 }
    }

    let tmpPackDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("q1n-pack-test-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: tmpPackDir)
    try? FileManager.default.createDirectory(at: tmpPackDir, withIntermediateDirectories: true)

    let goodPak0 = tmpPackDir.appendingPathComponent("pak0.pak")
    let goodPak1 = tmpPackDir.appendingPathComponent("pak1.pak")
    let badMagic = tmpPackDir.appendingPathComponent("bad-magic.pak")
    let badTrunc = tmpPackDir.appendingPathComponent("bad-trunc.pak")
    let badAlign = tmpPackDir.appendingPathComponent("bad-align.pak")
    let badZero = tmpPackDir.appendingPathComponent("bad-zero.pak")
    let wrongPak1 = tmpPackDir.appendingPathComponent("wrong-pak1.pak")

    writePack(goodPak0, entries: ["maps/start.bsp"])
    writePack(goodPak1, entries: ["maps/e2m1.bsp", "maps/e4m8.bsp"])
    writeBadPack(badMagic, badKind: .magic)
    writeBadPack(badTrunc, badKind: .truncated)
    writeBadPack(badAlign, badKind: .unaligned)
    writeBadPack(badZero, badKind: .zeroSize)
    writePack(wrongPak1, entries: ["maps/dm9.bsp"])

    check("shared fast path ignores checkout", Q1NativeFastPath.playerDirectory(in: ["QOM_SHARED": "1", "Q1M_WORK": "/checkout"]) == nil)
    check("PACK validator accepts valid pak0.pak", Q1NativeDepotWatcher.isValidQuakePack(goodPak0))
    check("PACK validator accepts valid pak1.pak with maps/e2m1.bsp", Q1NativeDepotWatcher.isValidQuakePack(goodPak1, requireEntry: "maps/e2m1.bsp"))
    check("PACK validator rejects bad magic", !Q1NativeDepotWatcher.isValidQuakePack(badMagic))
    check("PACK validator rejects out-of-bounds dir_offset+dir_size", !Q1NativeDepotWatcher.isValidQuakePack(badTrunc))
    check("PACK validator rejects unaligned dir_size (% 64 != 0)", !Q1NativeDepotWatcher.isValidQuakePack(badAlign))
    check("PACK validator rejects zero dir_size", !Q1NativeDepotWatcher.isValidQuakePack(badZero))
    check("PACK validator rejects pak1.pak without maps/e2m1.bsp", !Q1NativeDepotWatcher.isValidQuakePack(wrongPak1, requireEntry: "maps/e2m1.bsp"))

    let readySkip = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "1",
      "pref_fps": "231",
      "pref_debug_logging": "1",
    ]
    let readyUncapped = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "0",
      "pref_debug_logging": "0",
    ]
    let invalidFPSSkip = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "999",
      "pref_debug_logging": "0",
    ]
    let readyNoSkip = [
      "ready": "1",
      "pref_skip_launcher": "0",
      "pref_metal_hud": "1",
      "pref_fps": "308",
      "pref_debug_logging": "0",
    ]
    let missingDataSkip = [
      "ready": "0",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "308",
      "pref_debug_logging": "0",
    ]

    check("skip_launcher=0 shows window",
          Q1NativeFastPath.evaluate(status: readyNoSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "skip_launcher disabled"))
    check("missing game files shows window even when skip_launcher=1",
          Q1NativeFastPath.evaluate(status: missingDataSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "game files not ready"))
    check("Option held overrides skip_launcher=1",
          Q1NativeFastPath.evaluate(status: readySkip, optionHeld: true, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "option held"))
    check("pending update overrides skip_launcher=1",
          Q1NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: true, launchedByAppLauncher: true) == .showWindow(reason: "update pending"))
    check("standalone launch without launcher shows window",
          Q1NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: false) == .showWindow(reason: "not launched by launcher"))
    check("skip_launcher=1 with ready files hands over with saved HUD, 231 fps, and debug logging",
          Q1NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(Q1NativeLaunchPlan(game: .quakeWorld, metalHUD: true, frameCap: .fps231, debugLogging: true)))
    check("skip_launcher=1 supports uncapped fps=0",
          Q1NativeFastPath.evaluate(status: readyUncapped, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(Q1NativeLaunchPlan(game: .quakeWorld, metalHUD: false, frameCap: .uncapped, debugLogging: false)))
    check("skip_launcher=1 defaults unknown pref_fps to 308",
          Q1NativeFastPath.evaluate(status: invalidFPSSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(Q1NativeLaunchPlan(game: .quakeWorld, metalHUD: false, frameCap: .fps308, debugLogging: false)))
    let singleSkip = readySkip.merging([
      "ready": "0",
      "pref_game": "rerelease/my mod",
      "sp_installed": "classic/id1,rerelease/id1",
      "sp_rerelease_mods": "my mod:local",
    ]) { $1 }
    func singleDecision(_ changes: [String: String]) -> Q1NativeFastPath.Decision {
      Q1NativeFastPath.evaluate(status: singleSkip.merging(changes) { $1 }, optionHeld: false, updatePending: false, launchedByAppLauncher: true)
    }
    check("skip_launcher=1 hands over to a mod without QuakeWorld data",
          singleDecision([:]) == .handover(Q1NativeLaunchPlan(game: .single(.rerelease, "my mod"), metalHUD: true, frameCap: .fps231, debugLogging: true)))
    check("skip_launcher=1 shows the window for a lost mod, a lost campaign and a mod without its base game",
          [["sp_rerelease_mods": ""], ["pref_game": "rerelease/hipnotic", "sp_available": "rerelease/hipnotic"], ["sp_installed": "classic/id1"]]
            .allSatisfy { singleDecision($0) == .showWindow(reason: "game files not ready") })
    func files(_ status: [String: String]) -> Q1NativeSinglePlayer { Q1NativeSinglePlayer(status: status) }
    check("a rerelease that is still downloading holds back the finished original",
          files(["sp_available": "classic/id1", "sp_classic_ready": "1", "sp_problem": "rerelease/QuakeEX.kpf:growing"]).isDownloading)
    check("a changed QuakeEX.kpf is reported as a changed import",
          files(["sp_problem": "installed/rerelease/QuakeEX.kpf:missing"]).summary(of: .single(.rerelease, "mg1")).contains("imported files of Quake changed"))
    check("a saved game moves to the edition that is imported",
          files(["sp_installed": "rerelease/id1,rerelease/rogue"]).resolve(.single(.classic, "rogue")) == .single(.rerelease, "rogue"))
    check("skip_launcher=1 never swaps editions", singleDecision(["pref_game": "classic/id1", "sp_installed": "rerelease/id1"]) == .showWindow(reason: "game files not ready"))
    check("launchArguments omits -condebug when debugLogging is false",
          Q1NativeOnboardingModel.launchArguments(frameCap: .fps308, debugLogging: false) == "+cl_maxfps 308")
    check("launchArguments includes -condebug when debugLogging is true",
          Q1NativeOnboardingModel.launchArguments(frameCap: .fps231, debugLogging: true) == "+cl_maxfps 231 -condebug")
    check("launchArguments formats uncapped as cl_maxfps 0",
          Q1NativeOnboardingModel.launchArguments(frameCap: .uncapped, debugLogging: false) == "+cl_maxfps 0")
    check("shared LauncherProfile.q1 matches Q1 gameID, release prefix, and artwork pair",
          LauncherProfile.q1.gameID == Q1NativeArt.gameID &&
            LauncherProfile.q1.releasePrefix == "quake1-v" &&
            LauncherProfile.q1.artwork.backgroundResource == "q1-background.jpg" &&
            LauncherProfile.q1.artwork.logoResource == "q1-logo.png")
    let unappliedConfigModel = Q1NativeOnboardingModel(status: ["home_config_present": "yes"])
    let proDefaultsModel = Q1NativeOnboardingModel(status: ["home_config_present": "yes", "pro_defaults_applied": "1"])
    check("proDefaultsApplied is backed by saved state and not inferred from home_config_present",
          !unappliedConfigModel.proDefaultsApplied && proDefaultsModel.proDefaultsApplied)
    let lostMod = Q1NativeGame.single(.rerelease, "arcane")
    let found = ["sp_schema": "1", "sp_available": "rerelease/id1", "sp_rerelease_ready": "1", "sp_rerelease_source": "depot"]
    let withQuake = Q1NativeSinglePlayer(status: found.merging(["sp_installed": "rerelease/id1"]) { $1 })
    check("a saved mod without Quake offers the Quake files that were found",
          Q1NativeSinglePlayer(status: found).nextImport(for: lostMod) == .single(.rerelease, "id1"))
    check("a saved mod that is gone offers no import once Quake is installed", withQuake.nextImport(for: lostMod) == nil)
    let updateMarker = tmpPackDir.appendingPathComponent("quake-metal.available")
    try? "1.0.1\n".write(to: updateMarker, atomically: true, encoding: .utf8)
    let prevMarker = ProcessInfo.processInfo.environment["QOM_UPDATE_AVAILABLE"]
    setenv("QOM_UPDATE_AVAILABLE", updateMarker.path, 1)
    Q1NativeUpdates.state.offerDismissed = false
    check("Q1NativeUpdates reads pending marker without deleting it and exposes offer",
          Q1NativeUpdates.availableVersion == "1.0.1" &&
            Q1NativeUpdates.hasPendingOffer &&
            FileManager.default.fileExists(atPath: updateMarker.path))
    Q1NativeUpdates.dismissOffer()
    check("Q1NativeUpdates.dismissOffer hides offer while preserving marker file",
          !Q1NativeUpdates.hasPendingOffer &&
            Q1NativeUpdates.availableVersion == "1.0.1" &&
            FileManager.default.fileExists(atPath: updateMarker.path))
    Q1NativeUpdates.state.offerDismissed = false
    if let prevMarker {
      setenv("QOM_UPDATE_AVAILABLE", prevMarker, 1)
    } else {
      unsetenv("QOM_UPDATE_AVAILABLE")
    }
    try? FileManager.default.removeItem(at: tmpPackDir)

    let env = ProcessInfo.processInfo.environment
    if failures == 0, env["FIRSTSTART_SKIP_EXEC"] == "1" {
      let optionHeld = env["FIRSTSTART_OPTION_HELD"] == "1"
      let updatePending = env["FIRSTSTART_UPDATE_PENDING"] == "1"
      let expectNoExec = optionHeld || updatePending || env["FIRSTSTART_EXPECT_NO_EXEC"] == "1"
      fflush(stdout)
      Q1NativeFastPath.tryImmediateHandover(optionHeld: optionHeld, updatePending: updatePending)
      if expectNoExec {
        print("ok    fast-path did not exec when guarded")
        exit(0)
      }
      print("FAIL  fast-path did not exec launcher")
      exit(3)
    }

    print(failures == 0 ? "q1-native skip-launcher: all hold" : "q1-native skip-launcher: \(failures) FAILED")
    exit(failures == 0 ? 0 : 5)
  }

  private enum BadPackKind {
    case magic, truncated, unaligned, zeroSize
  }

  private static func appendLE32(_ value: UInt32, to data: inout Data) {
    data.append(UInt8(value & 0xFF))
    data.append(UInt8((value >> 8) & 0xFF))
    data.append(UInt8((value >> 16) & 0xFF))
    data.append(UInt8((value >> 24) & 0xFF))
  }

  private static func writePack(_ url: URL, entries: [String]) {
    let bodyChunk = 64
    let body = Data(repeating: 0x78, count: bodyChunk * entries.count)
    var dir = Data()
    for (i, name) in entries.enumerated() {
      var nameBytes = Array(name.utf8.prefix(55))
      while nameBytes.count < 56 { nameBytes.append(0) }
      dir.append(contentsOf: nameBytes)
      appendLE32(UInt32(12 + bodyChunk * i), to: &dir)
      appendLE32(UInt32(bodyChunk), to: &dir)
    }
    var out = Data("PACK".utf8)
    appendLE32(UInt32(12 + body.count), to: &out)
    appendLE32(UInt32(dir.count), to: &out)
    out.append(body)
    out.append(dir)
    try? out.write(to: url, options: .atomic)
  }

  private static func writeBadPack(_ url: URL, badKind: BadPackKind) {
    var out = Data()
    switch badKind {
    case .magic:
      out.append(contentsOf: "NOPE".utf8)
      appendLE32(12, to: &out)
      appendLE32(64, to: &out)
      out.append(Data(repeating: 0, count: 64))
    case .truncated:
      out.append(contentsOf: "PACK".utf8)
      appendLE32(12, to: &out)
      appendLE32(128, to: &out)
      out.append(Data(repeating: 0, count: 64))
    case .unaligned:
      out.append(contentsOf: "PACK".utf8)
      appendLE32(12, to: &out)
      appendLE32(65, to: &out)
      out.append(Data(repeating: 0, count: 65))
    case .zeroSize:
      out.append(contentsOf: "PACK".utf8)
      appendLE32(12, to: &out)
      appendLE32(0, to: &out)
      out.append(Data(repeating: 0, count: 64))
    }
    try? out.write(to: url, options: .atomic)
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
