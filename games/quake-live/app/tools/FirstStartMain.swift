// FirstStart: the program a native game's bundle shows before the game when its data is not
// there yet, or when Option is held at opening (glmt/host: the launcher's `window` line). It
// asks which game files to play with, gets them through the game's script, and on Play becomes
// the game by an exec in place (applauncher_handover.h).
//
// It lives in the game's bundle: Contents/MacOS/FirstStart, with in Contents/Resources
//   first-start.conf   game=quake (or quake2), script=<the game's script> and, where the
//                      bundle carries the shared backend, backend=<qom.zsh> for "Get It from
//                      Steam"; both paths from Resources
//   Fonts/, Art/       the kit's typeface and the game's two pictures
// FIRSTSTART_GAME, FIRSTSTART_SCRIPT and FIRSTSTART_BACKEND (absolute paths) stand in for the
// file, for a test.
//
// FirstStart --render <folder>: every state of the window for both games as PNGs, without
// showing anything; a picture is named after its frame in the design file (not published).
//
// FirstStart --drive steam|folder|free: without a window, what a press on Play does with that
// source chosen: the script's `use`, its status followed, and then the hand-over. When it works
// this process is the launcher from there on; it comes back, with exit code 3 and the reason,
// only when it did not. With `folder`, FIRSTSTART_FOLDER is the folder Choose… would have
// given, and it is looked at first.
// FirstStart --drive old: Download on Steam beside a QL on Mac 0.1.0 install: the question and its
// answers, and the download going on by itself after "Start with a New Steam".
// FirstStart --drive get: what a press on Download on Steam does, to its end: exit 0 when the
// choices are back with Steam's copy the game's source, 3 with the reason otherwise.
// Both for test-handover.zsh.
//
// FirstStart --check-updates: asks the app's update feed without showing anything and leaves a
// file for the launcher when there is an update (FirstStartUpdates.swift). The launcher starts
// it beside the game, at most once a day.

import AppKit
import CoreGraphics
import SwiftUI

@MainActor
enum FirstStartSetup {
  static func config() -> (gameID: String, script: URL?, backend: URL?) {
    let resources = Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
    let conf = (try? String(contentsOf: resources.appendingPathComponent("first-start.conf"), encoding: .utf8)).map(Backend.values) ?? [:]
    let environment = ProcessInfo.processInfo.environment
    let gameID = environment["FIRSTSTART_GAME"] ?? conf["game"] ?? ""
    func path(_ variable: String, _ key: String) -> URL? {
      if let path = environment[variable], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
      if let path = conf[key], !path.isEmpty { return resources.appendingPathComponent(path) }
      return nil
    }
    return (gameID, path("FIRSTSTART_SCRIPT", "script"), path("FIRSTSTART_BACKEND", "backend"))
  }

  static var isQLNative: Bool { config().gameID == QLNativeArt.gameID }

  static func model() -> FirstStartModel {
    let cfg = config()
    let game = NativeGame.named(cfg.gameID) ?? .quake
    let model = FirstStartModel(game: game, script: cfg.script, backend: cfg.backend)
    if cfg.script == nil { model.problem = "This copy of \(game.name) has no first-start.conf: the window cannot fetch anything." }
    return model
  }

  static func qlNativeModel() -> QLNativeOnboardingModel {
    let cfg = config()
    let model = QLNativeOnboardingModel(script: cfg.script)
    if cfg.script == nil { model.problem = "This copy of \(QLNativeArt.name) has no first-start.conf: the window cannot import files." }
    return model
  }
}

final class FirstStartDelegate: NSObject, NSApplicationDelegate {
  // closing the window is quitting: nothing else of the app is on screen. Play never closes it
  // (the exec takes it away), so this cannot end the app before the game starts.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct FirstStartApp: App {
  @NSApplicationDelegateAdaptor(FirstStartDelegate.self) private var delegate
  @StateObject private var model = FirstStartSetup.model()
  @StateObject private var qlNative = FirstStartSetup.qlNativeModel()
  private let isQLNative = FirstStartSetup.isQLNative

  var body: some Scene {
    Window(isQLNative ? QLNativeArt.name : model.game.name, id: "first-start") {
      Group {
        if isQLNative {
          QLNativeOnboardingWindow(model: qlNative)
            .launcherWindow()
            .containerBackground(LauncherProfile.ql.palette.base, for: .window)
            .preferredColorScheme(.dark)
            .onAppear {
              qlNative.start()
              FirstStartUpdates.windowOpened()
            }
            .onDisappear {
              qlNative.stop()
            }
        } else {
          FirstStartWindow(model: model)
            .underTitleBar()
            .containerBackground(model.game.theme.bg, for: .window)
            .preferredColorScheme(.dark)
            .onAppear {
              model.start()
              FirstStartUpdates.windowOpened()
            }
        }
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
        Button("Check for Updates…") { FirstStartUpdates.checkNow() }
          .disabled(!FirstStartUpdates.hasFeed)
        if isQLNative {
          Divider()
          Button("Open Config Folder") {
            qlNative.openConfigFolder()
          }
          .disabled(qlNative.homeConfigDir == nil)
          Button(qlNative.collectingLogs ? "Collecting Logs…" : "Collect Logs…") {
            qlNative.collectLogs()
          }
          .disabled(qlNative.collectingLogs)
        }
      }
    }
  }
}

@MainActor
enum QLNativeFastPath {
  enum Decision: Equatable {
    case showWindow(reason: String)
    case handover(metalHUD: Bool, frameCap: QLNativeFrameCap, debugLogging: Bool)
  }

  static func optionKeyHeld() -> Bool {
    CGEventSource.flagsState(.hidSystemState).contains(.maskAlternate)
  }

  static var updatePromptPending: Bool {
    FirstStartUpdates.broughtForAnUpdate ||
      (FirstStartUpdates.marker.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
  }

  static func evaluate(
    status: [String: String],
    optionHeld: Bool,
    updatePending: Bool,
    launchedByAppLauncher: Bool
  ) -> Decision {
    guard launchedByAppLauncher else { return .showWindow(reason: "not launched by applauncher") }
    guard !optionHeld else { return .showWindow(reason: "option held") }
    guard !updatePending else { return .showWindow(reason: "update pending") }
    guard status["ready"] == "1" else { return .showWindow(reason: "game files not ready") }
    guard status["pref_skip_launcher"] == "1" else { return .showWindow(reason: "skip_launcher disabled") }
    let metalHUD = status["pref_metal_hud"] == "1"
    let frameCap = QLNativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .config
    let debugLogging = status["pref_debug_logging"] == "1"
    return .handover(metalHUD: metalHUD, frameCap: frameCap, debugLogging: debugLogging)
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
    if let qlnWork = environment["QLN_WORK"], !qlnWork.isEmpty {
      let prefsURL = URL(fileURLWithPath: qlnWork).appendingPathComponent("prefs.conf")
      guard let contents = try? String(contentsOf: prefsURL, encoding: .utf8) else { return false }
      return Backend.values(contents)["skip_launcher"] == "1"
    }
    let result = runScriptSync(script: script, arguments: ["prefs", "get", "skip_launcher"], environment: environment)
    guard result.code == 0 else { return true }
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
    guard let resolvedScript = script ?? FirstStartSetup.config().script else { return }
    guard isSkipLauncherEnabled(script: resolvedScript, environment: resolvedEnvironment) else { return }
    let status = readStatusSync(script: resolvedScript, environment: resolvedEnvironment)
    guard case let .handover(metalHUD, frameCap, debugLogging) = evaluate(
      status: status,
      optionHeld: resolvedOptionHeld,
      updatePending: resolvedUpdatePending,
      launchedByAppLauncher: resolvedLaunched
    ) else {
      return
    }
    QLNativeOnboardingModel.applyLaunchEnvironment(
      metalHUD: metalHUD,
      frameCap: frameCap,
      debugLogging: debugLogging,
      environment: resolvedEnvironment
    )
    _ = applauncher_play(CommandLine.unsafeArgv)
  }
}

@main
enum FirstStartMain {
  @MainActor static func main() {
    let arguments = CommandLine.arguments
    if let i = arguments.firstIndex(of: "--render"), i + 1 < arguments.count {
      FirstStartRender.run(into: URL(fileURLWithPath: arguments[i + 1]))
    } else if let i = arguments.firstIndex(of: "--drive"), i + 1 < arguments.count {
      FirstStartDrive.run(source: arguments[i + 1])
    } else if arguments.contains("--check-updates") {
      FirstStartUpdates.check()
    } else {
      if FirstStartSetup.isQLNative {
        QLNativeFastPath.tryImmediateHandover()
      }
      Kit.registerFonts()
      FirstStartApp.main()
    }
  }
}

@MainActor
enum FirstStartRender {
  static func run(into folder: URL) {
    NSApplication.shared.setActivationPolicy(.prohibited)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard Kit.registerFonts() else { fail("the display face (\(Kit.displayFont)) is not in \(Kit.resources.path)/Fonts") }

    // per game: the frames' ids, the sample folder and the sample amounts the frames use
    let games: [(NativeGame, [String], String, (Int, Int), (Int, Int))] = [
      (.quake, ["Flsxz", "F4XKP2", "FCKEu", "xyUv0", "IzeS5", "Kzg0o"], "/Volumes/QUAKE/id1", (38, 95), (212, 468)),
      (.quake2, ["jL181", "zsLkp", "pCM3L", "iUSYM", "pw0ip", "C6gaKF"], "/Volumes/QUAKE2/baseq2", (210, 525), (21, 39)),
    ]
    var count = 0
    var drawn = 0
    for (game, ids, sampleFolder, steamMB, freeMB) in games {
      // a tree with one game's pictures (that game's own repository) draws that game only
      let files = [game.header.hero.file, game.header.logo.file]
      let missing = files.filter { Kit.art($0) == nil }
      if missing.count == files.count {
        print("left out: \(game.name) (its pictures are not in \(Kit.resources.path)/Art)")
        continue
      }
      if let file = missing.first { fail("\(file) is not in \(Kit.resources.path)/Art") }
      drawn += 1
      // statuses as the real script prints them (read from scripts/q1.zsh on 2026-11-24)
      let absent = ["ready": "0", "source": "", "steam": "absent", "folder_state": "none", "free": "absent", "busy": ""]
      let installing = absent.merging(["steam": "installing", "steam_bytes": String(steamMB.0 << 20), "steam_total": String(steamMB.1 << 20)]) { $1 }
      let found = absent.merging(["steam": "found"]) { $1 }
      let downloading = ["free": "downloading", "free_bytes": String(freeMB.0 << 20), "free_total": String(freeMB.1 << 20), "busy": "use-free"]
      // a folder that was chosen and taken: the script makes it the game's source at once
      let taken = absent.merging(["folder": sampleFolder, "folder_state": "ok", "folder_message": "\(game.folderFile) found.",
                                   "free": "ready", "ready": "1", "source": "folder"]) { $1 }
      typealias M = FirstStartModel
      let states: [(String, FirstStartModel)] = [
        // the design's frames
        ("\(ids[0])-steams-copy-found", M(game: game, status: found)),
        ("\(ids[1])-not-in-steam-yet", M(game: game, status: absent)),
        ("\(ids[2])-getting-it-from-steam", M(game: game, status: installing, gettingFromSteam: true)),
        ("\(ids[3])-a-folder-chosen", M(game: game, status: taken)),
        ("\(ids[4])-the-free-version-first-download", M(game: game, status: absent.merging(downloading) { $1 }, choice: .free, playing: .free)),
        // the four of the frame "Other states", each as the whole window
        ("\(ids[5])-1-folder-without-the-file",
         M(game: game, status: absent.merging(["folder": "/Users/you/Downloads", "folder_state": "missing",
                                               "folder_message": "No \(game.folderFile) in that folder."]) { $1 }, choice: .folder)),
        ("\(ids[5])-2-steam-is-installing", M(game: game, status: installing)),
        ("\(ids[5])-3-a-download-failed",
         M(game: game, status: absent.merging(["free": "failed", "free_message": "The download stopped. Check the network connection."]) { $1 }, choice: .free)),
        ("\(ids[5])-4-opened-again-in-use", M(game: game, status: found.merging(["source": "steam", "ready": "1", "free": "ready"]) { $1 }, openedOn: .steam)),
        // states without a frame
        ("x-\(game.id)-getting-wine-first", M(game: game, status: absent.merging(["steam": "no-engine"]) { $1 }, gettingFromSteam: true)),
        ("x-\(game.id)-waiting-for-the-sign-in", M(game: game, status: absent, gettingFromSteam: true)),
        ("x-\(game.id)-steams-files-being-copied", M(game: game, status: found.merging(downloading) { $1 }, gettingFromSteam: true)),
        ("x-\(game.id)-a-chosen-folder-fetches-the-free-files",
         M(game: game, status: absent.merging(["folder": sampleFolder, "folder_state": "ok", "folder_message": "\(game.folderFile) found."]) { $1 }
            .merging(downloading) { $1 }, choice: .folder)),
        ("x-\(game.id)-the-free-version-chosen", M(game: game, status: absent, choice: .free)),
        ("x-\(game.id)-free-in-use", M(game: game, status: absent.merging(["free": "ready", "source": "free", "ready": "1"]) { $1 }, openedOn: .free)),
        ("x-\(game.id)-a-wrong-file-in-the-folder",
         M(game: game, status: absent.merging(["folder": "/Users/you/Downloads", "folder_state": "missing",
                                               "folder_message": "That \(game.folderFile) is not the full game's."]) { $1 }, choice: .folder)),
        ("x-\(game.id)-steam-not-in-this-build",
         M(game: game, status: absent, problem: "Getting \(game.name) from Steam is not in this build yet. Use a folder with \(game.folderFile), or \(game.freeTitle.lowercased()).")),
        // QL on Mac 0.1.0 has a Steam of its own: the question before Download on Steam (the pack's frame CLXwa, in this width)
        ("x-\(game.id)-ql-on-mac-found", M(game: game, status: absent, oldInstall: true)),
        ("x-\(game.id)-ql-on-mac-found-a-new-steam-chosen", { let m = M(game: game, status: absent, oldInstall: true)
                                                               m.old.way = .newSteam
                                                               return m }()),
        ("x-\(game.id)-could-not-start", M(game: game, status: found, problem: "\(game.name) could not be started: No such file or directory.")),
      ]
      for (name, model) in states {
        KitPicture.write(FirstStartWindow(model: model), background: game.theme.bg, to: folder.appendingPathComponent("\(name).png"))
        count += 1
      }
    }
    let qlFiles = [LauncherProfile.ql.artwork.backgroundResource, LauncherProfile.ql.artwork.logoResource]
    let qlMissing = qlFiles.filter { Kit.art($0) == nil }
    if qlMissing.isEmpty {
      drawn += 1
      let homeCfg = "/Users/you/Library/Application Support/Quake Live Native/home/baseq3"
      let depotDir = "/Users/you/Library/Application Support/Steam/steamapps/content/app_282440/depot_282441"
      let crossoverDir = "/Users/you/Library/Application Support/CrossOver/Bottles/Steam/drive_c/Program Files (x86)/Steam/steamapps/common/Quake Live"
      let oldQLDir = "/Users/you/Library/Application Support/QL on Mac/bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake Live"
      let empty = [
        "ready": "0",
        "source": "",
        "data": "",
        "depot": "absent",
        "depot_dir": depotDir,
        "steam": "absent",
        "folder_state": "none",
        "home_config_present": "no",
        "home_config_dir": homeCfg,
        "pref_metal_hud": "0",
        "pref_fps": "config",
        "pref_skip_launcher": "0",
        "pref_debug_logging": "0",
        "busy": "",
      ]
      let readyDepot = empty.merging([
        "ready": "1",
        "source": "depot",
        "data": "/Users/you/Library/Application Support/Quakes on Mac/games/quakelive/data/current",
        "in_use_path": depotDir,
        "in_use_label": "Steam (macOS)",
        "depot": "found",
        "depot_copied": "1",
        "data_webpak": "1",
        "data_binpk3": "1",
      ]) { $1 }
      let bottle = empty.merging([
        "steam": "found",
        "steam_dir": crossoverDir,
        "bottle_source": "CrossOver (Steam)",
        "detected_config_dir": "\(crossoverDir)/baseq3",
        "detected_config_label": "CrossOver (Steam)",
        "detected_config_count": "4",
      ]) { $1 }
      let readyOldQLImported = empty.merging([
        "ready": "1",
        "source": "steam",
        "data": "/Users/you/Library/Application Support/Quakes on Mac/games/quakelive/data/current",
        "in_use_path": oldQLDir,
        "in_use_label": "Previous QL on Mac install",
        "steam": "found",
        "steam_dir": oldQLDir,
        "bottle_source": "Previous QL on Mac install",
        "data_webpak": "1",
        "data_binpk3": "1",
        "home_config_present": "yes",
        "imported_config_from": "\(oldQLDir)/baseq3",
        "detected_config_dir": "\(oldQLDir)/baseq3",
        "detected_config_label": "Previous QL on Mac install",
        "detected_config_count": "3",
        "pref_metal_hud": "1",
        "pref_fps": "250",
        "pref_skip_launcher": "1",
        "pref_debug_logging": "1",
      ]) { $1 }
      let readyWithDetectedConfig = readyDepot.merging([
        "detected_config_dir": "/Users/you/Library/Application Support/Steam/steamapps/common/Quake Live/baseq3",
        "detected_config_label": "Steam (macOS)",
        "detected_config_count": "3",
        "pref_metal_hud": "1",
        "pref_fps": "125",
      ]) { $1 }
      let watchingSnap = QLNativeDepotSnapshot(
        depotExists: true,
        pakBytes: 612_000_000,
        pakExpected: QLNativeArt.defaultPak00Size,
        pakMagicOK: false,
        pakStable: false,
        binPk3Bytes: 720_000,
        binPk3MagicOK: false,
        binPk3Stable: false,
        webPakBytes: 74_000_000,
        webPakMagicOK: true,
        webPakStable: false,
        hasTempFiles: false,
        pakOnlyStableSeconds: 0
      )
      let readySnap = QLNativeDepotSnapshot(
        depotExists: true,
        pakBytes: QLNativeArt.defaultPak00Size,
        pakExpected: QLNativeArt.defaultPak00Size,
        pakMagicOK: true,
        pakStable: true,
        binPk3Bytes: QLNativeArt.expectedBinPk3Size,
        binPk3MagicOK: true,
        binPk3Stable: true,
        webPakBytes: QLNativeArt.expectedWebPakSize,
        webPakMagicOK: true,
        webPakStable: true,
        hasTempFiles: false,
        pakOnlyStableSeconds: 0
      )
      let samplePatchNotes = LauncherReleasesModel(
        state: .loaded(entries: [
          LauncherReleaseEntry(
            id: "quakelive-v1.0.1",
            tagName: "quakelive-v1.0.1",
            version: "1.0.1",
            title: "Quake Live 1.0.1",
            badge: .available,
            url: LauncherProfile.ql.releasesFallbackURL,
            blocks: LauncherReleaseMarkdownParser.parse(
              "- Find Discord servers and community sites in Social.\n- See your FPS cap and active config before you launch Quake Live.\n- Read patch notes before installing an update."
            )
          ),
          LauncherReleaseEntry(
            id: "quakelive-v1.0.0",
            tagName: "quakelive-v1.0.0",
            version: "1.0.0",
            title: "Quake Live 1.0.0",
            badge: .installed,
            url: LauncherProfile.ql.releasesFallbackURL,
            blocks: LauncherReleaseMarkdownParser.parse(
              "- Import Quake Live from Steam or an existing folder.\n- Run ioquakezero natively on Apple silicon.\n- Set the frame cap to Config, 125 or 250 FPS."
            )
          ),
        ]),
        installedVersion: "1.0.0",
        offeredVersion: "1.0.1",
        githubURL: LauncherProfile.ql.releasesFallbackURL
      )
      typealias Q = QLNativeOnboardingModel
      let readyModel = Q(status: readyDepot, choice: .depot, phase: .choices, steamApp: .running, autoCloned: true, openedOn: .depot)
      let qlStates: [(String, QLNativeOnboardingWindow)] = [
        ("qln-1-first-launch-depot", QLNativeOnboardingWindow(
          model: Q(status: empty, choice: .depot, phase: .choices, steamApp: .running),
          setupStep: .chooseSource
        )),
        ("qln-2-depot-guide-watching", QLNativeOnboardingWindow(
          model: Q(status: empty, choice: .depot, phase: .depotGuide, steamApp: .running, depotSnapshot: watchingSnap, copiedFeedback: true)
        )),
        ("qln-3-depot-guide-cloning", QLNativeOnboardingWindow(
          model: Q(
            status: empty.merging(["import_bytes": "612000000", "import_total": "1091563621"]) { $1 },
            choice: .depot,
            phase: .depotGuide,
            steamApp: .running,
            depotSnapshot: readySnap,
            using: true
          )
        )),
        ("qln-4-ready-steam-running", QLNativeOnboardingWindow(model: readyModel)),
        ("qln-5-steam-not-running-prompt", QLNativeOnboardingWindow(
          model: Q(status: readyDepot, choice: .depot, phase: .steamPrompt, steamApp: .stopped, openedOn: .depot)
        )),
        ("qln-6-crossover-bottle-found", QLNativeOnboardingWindow(
          model: Q(status: bottle, choice: .steam, phase: .choices, steamApp: .running),
          setupStep: .chooseSource
        )),
        ("qln-7-folder-missing-pak", QLNativeOnboardingWindow(
          model: Q(
            status: empty.merging(["folder": "/Users/you/Downloads", "folder_state": "missing", "folder_message": "No pak00.pk3 in that folder."]) { $1 },
            choice: .folder,
            phase: .choices,
            steamApp: .running
          ),
          setupStep: .chooseSource
        )),
        ("qln-8-first-launch-steam-absent", QLNativeOnboardingWindow(
          model: Q(status: empty, choice: .depot, phase: .choices, steamApp: .absent),
          setupStep: .steamAction
        )),
        ("qln-9-steam-absent-prompt", QLNativeOnboardingWindow(
          model: Q(status: readyDepot, choice: .depot, phase: .steamPrompt, steamApp: .absent, openedOn: .depot)
        )),
        ("qln-10-settings-graphics", QLNativeOnboardingWindow(
          model: Q(status: readyOldQLImported, choice: .steam, phase: .choices, steamApp: .running, openedOn: .steam),
          navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "graphics")
        )),
        ("qln-11-settings-config", QLNativeOnboardingWindow(
          model: Q(status: readyWithDetectedConfig, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot),
          navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "config")
        )),
        ("qln-12-settings-game", QLNativeOnboardingWindow(
          model: readyModel,
          navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "game")
        )),
        ("qln-13-settings-updates", QLNativeOnboardingWindow(
          model: readyModel,
          navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "updates")
        )),
        ("qln-14-settings-recovery", QLNativeOnboardingWindow(
          model: Q(status: readyOldQLImported, choice: .steam, phase: .choices, steamApp: .running, openedOn: .steam),
          navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "recovery")
        )),
        ("qln-15-social", QLNativeOnboardingWindow(
          model: readyModel,
          navigation: LauncherNavigationState(activeDrawer: .social)
        )),
        ("qln-16-legal", QLNativeOnboardingWindow(
          model: readyModel,
          navigation: LauncherNavigationState(activeDrawer: .legal)
        )),
        ("qln-17-license-reader", QLNativeOnboardingWindow(
          model: readyModel,
          navigation: LauncherNavigationState(activeDrawer: .legal, selectedLicenseID: "gpl2")
        )),
        ("qln-18-update-available", QLNativeOnboardingWindow(
          model: readyModel,
          offerVersion: "1.0.1",
          releases: samplePatchNotes
        )),
        ("qln-19-patch-notes", QLNativeOnboardingWindow(
          model: readyModel,
          navigation: LauncherNavigationState(activeDrawer: .patchNotes),
          offerVersion: "1.0.1",
          releases: samplePatchNotes
        )),
        ("qln-20-welcome", QLNativeOnboardingWindow(
          model: Q(status: empty, choice: .depot, phase: .choices, steamApp: .running),
          setupStep: .welcome
        )),
        ("qln-21-folder-verified", QLNativeOnboardingWindow(
          model: Q(
            status: empty.merging(["folder": "/Users/you/Games/Quake Live/baseq3/pak00.pk3", "folder_state": "ok", "folder_message": "pak00.pk3 and bin.pk3 found.", "folder_binpk3": "1"]) { $1 },
            choice: .folder,
            phase: .choices,
            steamApp: .running
          ),
          setupStep: .chooseSource
        )),
      ]
      for (name, view) in qlStates {
        KitPicture.write(
          view.frame(
            width: LauncherShellMetrics.referenceWidth,
            height: LauncherShellMetrics.referenceHeight
          ),
          background: LauncherProfile.ql.palette.base,
          to: folder.appendingPathComponent("\(name).png")
        )
        count += 1
      }
    } else if qlMissing.count < qlFiles.count, let file = qlMissing.first {
      fail("\(file) is not in \(Kit.resources.path)/Art")
    }
    if drawn == 0 { fail("no game's pictures are in \(Kit.resources.path)/Art") }
    print("rendered \(count) pictures into \(folder.path)")
  }

  private static func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("FirstStart: \(message)\n".utf8))
    exit(1)
  }
}

@MainActor
enum FirstStartDrive {
  static func run(source name: String) {
    NSApplication.shared.setActivationPolicy(.prohibited)
    if FirstStartSetup.isQLNative {
      runQLNative(mode: name)
    }
    let model = FirstStartSetup.model()
    model.start()
    guard wait(15, until: { model.loaded }) else {
      print("not handed over: the script gave no status")
      exit(2)
    }
    if name == "old" { old(model) }
    if name == "get" {
      model.choice = .steam
      model.getFromSteam()
      // (the backend is asked first whether QL on Mac has a Steam of its own: the download begins a moment later)
      let began = wait(15, until: { model.gettingFromSteam || model.problem != nil || model.old.isOpen }) && model.gettingFromSteam
      _ = wait(40, until: { (!model.gettingFromSteam && model.readyOn == .steam) || model.problem != nil })
      if began, model.problem == nil, model.readyOn == .steam, model.playing == nil {
        print("back at the choices: Steam's copy is the game's source")
        exit(0)
      }
      print("not fetched: \(model.problem ?? "the steps did not come to their end in 40 s")")
      exit(3)
    }
    guard let source = FirstStartModel.Source(rawValue: name) else {
      print("the source is steam, folder, free or get")
      exit(64)
    }
    model.choice = source
    if source == .folder, let folder = ProcessInfo.processInfo.environment["FIRSTSTART_FOLDER"] {
      var looked = false
      model.look(at: folder) { looked = true }
      _ = wait(15, until: { looked })
      print("looked at the folder: \(model.folderState), \(model.folderMessage)")
      fflush(stdout)   // (the exec that follows takes what is still in the buffer with it)
    }
    guard model.canPlay else {
      print("not handed over: Play is not available with this source as it is")
      exit(4)
    }
    model.play()
    // the exec takes this process away: what follows runs only if it did not happen
    _ = wait(30, until: { model.problem != nil })
    print("not handed over: \(model.problem ?? "nothing happened in 30 s")")
    exit(3)
  }

  // Download on Steam beside a QL on Mac 0.1.0 install that has a Steam of its own (the stand-in
  // backend's status says so): the question first, each of its answers, and after "Start with a
  // New Steam" the download goes on by itself, to its end. One line per check; exit 0 when all hold.
  private static func old(_ model: FirstStartModel) -> Never {
    var failures = 0
    func check(_ what: String, _ holds: Bool) {
      print((holds ? "ok    " : "FAIL  ") + what)
      if !holds { failures += 1 }
    }
    var opened = 0
    model.old.open = { opened += 1; return false }   // (nothing opens: a real QL on Mac may be on this Mac)
    model.choice = .steam
    check("nothing is asked before the button is pressed", !model.old.isOpen)
    model.getFromSteam()
    check("Download on Steam asks the backend first, and the question opens", wait(15, until: { model.old.isOpen }) && !model.checkingOld)
    check("nothing has started, and the download waits behind the question", !model.gettingFromSteam && model.old.somethingWaits)
    model.old.openOldApp()
    check("Open QL on Mac: asked of macOS once; not found here, and the window says so",
          opened == 1 && (model.old.problem ?? "").contains("was not found") && !model.gettingFromSteam)
    model.old.notNow()
    check("Not Now: the choices are back, nothing started, nothing waits", !model.old.isOpen && !model.gettingFromSteam && !model.old.somethingWaits)
    model.getFromSteam()
    check("Download on Steam again asks again", wait(15, until: { model.old.isOpen }) && !model.gettingFromSteam)
    model.old.way = .newSteam
    model.old.startWithNewSteam()
    check("Start with a New Steam: the download that waited goes on by itself", model.gettingFromSteam && !model.old.isOpen)
    _ = wait(40, until: { (!model.gettingFromSteam && model.readyOn == .steam) || model.problem != nil })
    check("to its end: back at the choices, Steam's copy is the game's source\(model.problem.map { " (\($0))" } ?? "")",
          model.problem == nil && model.readyOn == .steam && model.playing == nil && !model.gettingFromSteam)
    model.choice = .steam
    check("with Steam's copy found nothing would make a Steam any more: Play is the action", model.steam == "found" && model.canPlay)
    print(failures == 0 ? "old: all hold" : "old: \(failures) FAILED")
    exit(failures == 0 ? 0 : 5)
  }

  private static func runQLNative(mode: String) -> Never {
    if mode == "skip-launcher" {
      runQLNativeSkipLauncher()
    }

    let model = FirstStartSetup.qlNativeModel()
    var copied: [String] = []
    var openedURLs: [String] = []
    var openedSteamCount = 0
    var activatedCount = 0
    model.copyToClipboard = { copied.append($0) }
    model.openURL = { url in openedURLs.append(url.absoluteString); return true }
    model.openSteamApp = { openedSteamCount += 1; return true }
    model.activateWindow = { activatedCount += 1 }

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
      let expectedSize = Int64(ProcessInfo.processInfo.environment["QLN_TEST_PAK00_SIZE"] ?? "") ?? QLNativeArt.defaultPak00Size
      model.expectedPakSize = expectedSize
      model.probeSteamApp = { .running }
      model.refreshSteamApp()

      model.startSteamDepotGuide()
      check("guide transitions to depotGuide phase", model.phase == .depotGuide)
      check("copied download_depot command", copied == [QLNativeArt.depotCommand] && model.copiedFeedback)
      check("opened steam://open/console", openedURLs == [QLNativeArt.steamConsoleURL.absoluteString])

      try? FileManager.default.createDirectory(at: baseq3, withIntermediateDirectories: true)
      let pakURL = baseq3.appendingPathComponent("pak00.pk3")
      let binURL = baseq3.appendingPathComponent("bin.pk3")
      let webURL = depot.appendingPathComponent("web.pak")
      let partURL = depot.appendingPathComponent("pak00.pk3.part")
      let binPartURL = baseq3.appendingPathComponent("bin.pk3.part")
      func writeZip(_ url: URL, size: Int64, withEOCD: Bool) {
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

      FileManager.default.createFile(atPath: pakURL.path, contents: Data([0, 0, 0, 0]))
      if let fh = try? FileHandle(forWritingTo: pakURL) {
        try? fh.truncate(atOffset: UInt64(expectedSize))
        try? fh.close()
      }
      FileManager.default.createFile(atPath: partURL.path, contents: Data([1, 2, 3, 4]))
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check("zero-filled preallocated pak00.pk3 + .part does not trigger clone", !model.autoCloned && !model.using && model.phase == .depotGuide)

      try? FileManager.default.removeItem(at: partURL)
      writeZip(pakURL, size: expectedSize, withEOCD: false)
      writeZip(binURL, size: 2048, withEOCD: true)
      FileManager.default.createFile(atPath: webURL.path, contents: Data([0x04, 0x00, 0x00, 0x00, 0x01, 0x02, 0x03, 0x04]))
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check("pak00.pk3 missing ZIP EOCD (PK\\x05\\x06) does not trigger clone", !model.autoCloned && !model.using && model.phase == .depotGuide)

      writeZip(pakURL, size: expectedSize, withEOCD: true)
      try? FileManager.default.removeItem(at: binURL)
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check("missing baseq3/bin.pk3 does not trigger clone", !model.autoCloned && !model.using && model.phase == .depotGuide)

      writeZip(binURL, size: 2048, withEOCD: false)
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check("baseq3/bin.pk3 missing ZIP EOCD (PK\\x05\\x06) does not trigger clone", !model.autoCloned && !model.using && model.phase == .depotGuide)

      writeZip(binURL, size: 2048, withEOCD: true)
      FileManager.default.createFile(atPath: binPartURL.path, contents: Data([1, 2, 3, 4]))
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check("baseq3/.part temp file blocks clone even with valid ZIPs", !model.autoCloned && !model.using && model.phase == .depotGuide)
      check("activateWindow not called while waiting in depotGuide", activatedCount == 0)

      try? FileManager.default.removeItem(at: binPartURL)
      let cloned = wait(15, until: { model.autoCloned && model.readyOn == .depot && model.phase == .choices })
      check("live watcher auto-clones once complete ZIP pak00.pk3 + bin.pk3 + web.pak stabilize", cloned)
      check("activateWindow called once when depot auto-import returns to choices", activatedCount == 1)
      check("no problem reported after auto-clone", model.problem == nil)

      try? FileManager.default.removeItem(at: webURL)
      model.startSteamDepotGuide()
      let pakOnlyReady = wait(10, until: { model.depotSnapshot.pakReady && !model.depotSnapshot.webPakReady })
      check("pak00.pk3 ready without web.pak stays in depotGuide for manual import", pakOnlyReady && model.phase == .depotGuide && activatedCount == 1)
      model.importDepotAvailable()
      let manualImported = wait(15, until: { model.autoCloned && model.phase == .choices && !model.using })
      check("importDepotAvailable returns to choices and calls activateWindow", manualImported && activatedCount == 2 && model.problem == nil)
      print(failures == 0 ? "ql-native watch: all hold" : "ql-native watch: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "steam-prompt" {
      var steamState: QLNativeOnboardingModel.SteamAppState = .absent
      model.probeSteamApp = { steamState }
      model.refreshSteamApp()
      guard model.steamApp == .absent else {
        print("FAIL: expected steamApp == .absent, got \(model.steamApp)")
        exit(5)
      }
      model.startSteamDepotGuide()
      guard model.phase == .depotGuide, model.problem != nil, openedURLs.isEmpty else {
        print("FAIL: absent Steam startSteamDepotGuide did not report actionable guidance without opening steam://")
        exit(5)
      }
      model.cancelDepotGuide()
      guard model.phase == .choices, model.problem == nil, activatedCount == 1 else {
        print("FAIL: cancelDepotGuide did not return cleanly to choices and activate window (activatedCount=\(activatedCount))")
        exit(5)
      }
      model.openGetSteam()
      guard openedURLs == [QLNativeArt.getSteamURL.absoluteString] else {
        print("FAIL: openGetSteam did not open expected URL, got \(openedURLs)")
        exit(5)
      }
      model.play()
      guard wait(5, until: { model.phase == .steamPrompt }) else {
        print("FAIL: expected steamPrompt when Steam is absent, phase=\(model.phase)")
        exit(5)
      }
      model.dismissSteamPrompt()

      steamState = .stopped
      model.refreshSteamApp()
      model.play()
      let prompted = wait(5, until: { model.phase == .steamPrompt })
      guard prompted else {
        print("FAIL: expected steamPrompt when Steam is stopped, phase=\(model.phase)")
        exit(5)
      }
      model.triggerOpenSteam()
      guard openedSteamCount == 1, model.openingSteam else {
        print("FAIL: Open Steam did not trigger launcher hook")
        exit(5)
      }
      model.continueOffline()
      _ = wait(10, until: { model.problem != nil })
      print("not handed over: \(model.problem ?? "continueOffline did not exec")")
      exit(3)
    }

    if mode == "folder" {
      if let folder = ProcessInfo.processInfo.environment["FIRSTSTART_FOLDER"] {
        var looked = false
        model.look(at: folder) { looked = true }
        _ = wait(15, until: { looked })
        print("looked at the folder: \(model.folderState), \(model.folderMessage)")
        fflush(stdout)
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
      let wantFPS = QLNativeFrameCap(rawValue: env["FIRSTSTART_FPS"] ?? "250") ?? .fps250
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
      guard !model.homeConfigPresent else {
        print("FAIL: config was unexpectedly auto-imported")
        exit(5)
      }
      model.probeSteamApp = { .running }
      model.refreshSteamApp()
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
      var revealed: [String] = []
      model.revealConfigFolder = { url in
        revealed.append(url.path)
        return true
      }
      check("starts with clean default config (not auto-imported)", !model.homeConfigPresent && model.importedConfigFrom == nil)
      check("detected external config is surfaced", model.detectedConfigDir != nil && model.detectedConfigCount > 0)
      model.openConfigFolder()
      check("Open Folder invokes revealConfigFolder hook for home_config_dir",
            model.homeConfigDir != nil && revealed == [model.homeConfigDir ?? ""] && model.configProblem == nil)

      var importDone = false
      var importOK = false
      model.importDetectedConfig { ok in
        importOK = ok
        importDone = true
      }
      _ = wait(15, until: { importDone })
      check("explicit importDetectedConfig succeeds", importDone && importOK && model.configProblem == nil)
      check("status reflects imported config after explicit import",
            model.homeConfigPresent && model.importedConfigFrom != nil)
      var starterOK: Bool?
      model.applyStarterConfig { starterOK = $0 }
      check("Starter Config blocks simultaneous imports", model.configAction == .applyingStarter)
      model.importDetectedConfig { ok in check("concurrent import refused", !ok) }
      _ = wait(15, until: { starterOK != nil })
      check("Starter Config clears imported status and releases controls",
            starterOK == true && model.configAction == nil && model.configProblem == nil &&
            model.homeConfigPresent && model.importedConfigFrom == nil)
      print(failures == 0 ? "ql-native config-import: all hold" : "ql-native config-import: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "collect-logs" {
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      var alertZip: String?
      var alertProblem: String?
      var alertCount = 0
      var done = false
      model.screenLimitProvider = { "120 8.3 16.7" }
      model.presentCollectLogsResult = { zip, problem in
        alertZip = zip
        alertProblem = problem
        alertCount += 1
      }
      model.collectLogs { _, _ in
        done = true
      }
      check("collectingLogs becomes true while collecting", model.collectingLogs || done)
      _ = wait(15, until: { done })
      check("collectLogs finishes and clears collectingLogs", done && !model.collectingLogs)
      check("presentCollectLogsResult invoked once with zip path and no error",
            alertCount == 1 && alertProblem == nil && (alertZip.map { FileManager.default.fileExists(atPath: $0) } ?? false))
      print(failures == 0 ? "ql-native collect-logs: all hold" : "ql-native collect-logs: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "cancel-source-change" {
      let env = ProcessInfo.processInfo.environment
      guard let otherFolder = env["FIRSTSTART_OTHER_FOLDER"],
            let invalidFolder = env["FIRSTSTART_INVALID_FOLDER"] else {
        print("FAIL: FIRSTSTART_OTHER_FOLDER and FIRSTSTART_INVALID_FOLDER are required")
        exit(64)
      }
      guard model.readyOn == .folder, model.choice == .folder, model.canPlaySelected, model.playsAtOnce else {
        print("FAIL: expected ready folder source before change")
        exit(5)
      }
      var lookedOther = false
      model.look(at: otherFolder) { lookedOther = true }
      guard wait(15, until: { lookedOther }), model.looked != nil, !model.playsAtOnce else {
        print("FAIL: picking another folder did not stage looked folder")
        exit(5)
      }
      var lookedInvalid = false
      model.look(at: invalidFolder) { lookedInvalid = true }
      guard wait(15, until: { lookedInvalid }), model.looked != nil, !model.canPlaySelected else {
        print("FAIL: picking invalid folder did not mark looked invalid")
        exit(5)
      }
      model.cancelSourceChange()
      guard model.looked == nil, model.choice == .folder, model.canPlaySelected, model.playsAtOnce else {
        print("FAIL: cancelSourceChange did not restore active ready folder")
        exit(5)
      }
      model.probeSteamApp = { .running }
      model.refreshSteamApp()
      fflush(stdout)
      model.play()
      _ = wait(30, until: { model.problem != nil })
      print("not handed over: \(model.problem ?? "nothing happened in 30 s")")
      exit(3)
    }

    if mode == "play" || mode == "play-pending" {
      guard model.canPlaySelected else {
        print("not handed over: Play is not available")
        exit(4)
      }
      if mode == "play-pending" {
        model.probeSteamApp = { .running }
        model.setMetalHUD(true)
        model.setFrameCap(.fps125)
        guard model.playsAtOnce, model.hasPendingPrefsSave else {
          print("FAIL: expected immediate Play with unsaved preferences")
          exit(5)
        }
      }
      model.play()
      _ = wait(30, until: { model.problem != nil })
      print("not handed over: \(model.problem ?? "nothing happened in 30 s")")
      exit(3)
    }

    print("ql-native drive mode is watch, steam-prompt, folder, play, play-pending, cancel-source-change, launch-options, config-import, collect-logs, or skip-launcher")
    exit(64)
  }

  private static func runQLNativeSkipLauncher() -> Never {
    var failures = 0
    func check(_ what: String, _ holds: Bool) {
      print((holds ? "ok    " : "FAIL  ") + what)
      if !holds { failures += 1 }
    }
    let readySkip = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "1",
      "pref_fps": "125",
      "pref_debug_logging": "1",
    ]
    let readyNoSkip = [
      "ready": "1",
      "pref_skip_launcher": "0",
      "pref_metal_hud": "1",
      "pref_fps": "250",
      "pref_debug_logging": "0",
    ]
    let missingDataSkip = [
      "ready": "0",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "1",
      "pref_fps": "250",
      "pref_debug_logging": "0",
    ]
    let readyConfigSkip = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "config",
      "pref_debug_logging": "0",
    ]

    check("skip_launcher=0 shows window",
          QLNativeFastPath.evaluate(status: readyNoSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "skip_launcher disabled"))
    check("missing game files shows window even when skip_launcher=1",
          QLNativeFastPath.evaluate(status: missingDataSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "game files not ready"))
    check("Option held overrides skip_launcher=1",
          QLNativeFastPath.evaluate(status: readySkip, optionHeld: true, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "option held"))
    check("pending update overrides skip_launcher=1",
          QLNativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: true, launchedByAppLauncher: true) == .showWindow(reason: "update pending"))
    check("standalone launch without applauncher shows window",
          QLNativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: false) == .showWindow(reason: "not launched by applauncher"))
    check("skip_launcher=1 with ready files hands over with saved HUD, 125 fps, and debug logging",
          QLNativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: true, frameCap: .fps125, debugLogging: true))
    check("skip_launcher=1 with HUD off, Config fps, and debug off hands over cleanly",
          QLNativeFastPath.evaluate(status: readyConfigSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: false, frameCap: .config, debugLogging: false))

    let env = ProcessInfo.processInfo.environment
    if failures == 0, env["FIRSTSTART_SKIP_EXEC"] == "1" {
      let optionHeld = env["FIRSTSTART_OPTION_HELD"] == "1"
      let updatePending = env["FIRSTSTART_UPDATE_PENDING"] == "1"
      let expectNoExec = optionHeld || updatePending || env["FIRSTSTART_EXPECT_NO_EXEC"] == "1"
      fflush(stdout)
      QLNativeFastPath.tryImmediateHandover(optionHeld: optionHeld, updatePending: updatePending)
      if expectNoExec {
        print("ok    fast-path did not exec when guarded")
        exit(0)
      }
      print("FAIL  fast-path did not exec applauncher")
      exit(3)
    }

    print(failures == 0 ? "ql-native skip-launcher: all hold" : "ql-native skip-launcher: \(failures) FAILED")
    exit(failures == 0 ? 0 : 5)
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
