import AppKit
import CoreGraphics
import SwiftUI

extension KitMenuItem: @unchecked Sendable {}

@MainActor
enum Q2NativeSetup {
  static func config() -> (gameID: String, script: URL?) {
    let resources = Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
    let conf = (try? String(contentsOf: resources.appendingPathComponent("first-start.conf"), encoding: .utf8)).map(Backend.values) ?? [:]
    let environment = ProcessInfo.processInfo.environment
    let gameID = environment["FIRSTSTART_GAME"] ?? conf["game"] ?? Q2NativeArt.gameID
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

  static func model() -> Q2NativeOnboardingModel {
    let cfg = config()
    let model = Q2NativeOnboardingModel(script: cfg.script)
    if cfg.script == nil {
      model.problem = "This copy of \(Q2NativeArt.name) is missing its setup configuration and cannot import files."
    }
    return model
  }
}

final class Q2NativeDelegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct Q2NativeApp: App {
  @NSApplicationDelegateAdaptor(Q2NativeDelegate.self) private var delegate
  @StateObject private var model = Q2NativeSetup.model()

  var body: some Scene {
    Window(Q2NativeArt.name, id: "first-start") {
      Q2NativeOnboardingWindow(model: model)
        .launcherWindow()
        .containerBackground(LauncherProfile.q2.palette.base, for: .window)
        .preferredColorScheme(.dark)
        .onAppear {
          model.start()
          Q2NativeUpdates.windowOpened()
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
        Button("Check for Updates…") { Q2NativeUpdates.checkNow() }
          .disabled(!Q2NativeUpdates.hasFeed)
        Divider()
        Button("Open Game Folder") {
          model.openGameFolder()
        }
        .disabled(model.homeDir == nil)
        Button(model.collectingLogs ? "Collecting Logs…" : "Collect Logs…") {
          model.collectLogs()
        }
        .disabled(model.collectingLogs)
      }
    }
  }
}

@MainActor
enum Q2NativeFastPath {
  enum Decision: Equatable, Sendable {
    case showWindow(reason: String)
    case handover(metalHUD: Bool, frameCap: Q2NativeFrameCap, debugLogging: Bool)
  }

  static func optionKeyHeld() -> Bool {
    CGEventSource.flagsState(.hidSystemState).contains(.maskAlternate)
  }

  static var updatePromptPending: Bool {
    Q2NativeUpdates.broughtForAnUpdate ||
      (Q2NativeUpdates.marker.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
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
    let frameCap = Q2NativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .fps240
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
    if let q2mWork = environment["Q2M_WORK"], !q2mWork.isEmpty {
      let prefsURL = URL(fileURLWithPath: q2mWork).appendingPathComponent("prefs.conf")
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
    guard let resolvedScript = script ?? Q2NativeSetup.config().script else { return }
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
    Q2NativeOnboardingModel.applyLaunchEnvironment(
      metalHUD: metalHUD,
      frameCap: frameCap,
      debugLogging: debugLogging,
      environment: resolvedEnvironment
    )
    _ = applauncher_play(CommandLine.unsafeArgv)
  }
}

@main
enum Q2NativeMain {
  @MainActor static func main() {
    let arguments = CommandLine.arguments
    if let i = arguments.firstIndex(of: "--render"), i + 1 < arguments.count {
      Q2NativeRender.run(into: URL(fileURLWithPath: arguments[i + 1]))
    } else if let i = arguments.firstIndex(of: "--drive"), i + 1 < arguments.count {
      Q2NativeDrive.run(mode: arguments[i + 1])
    } else if arguments.contains("--check-updates") {
      Q2NativeUpdates.check()
    } else {
      Q2NativeFastPath.tryImmediateHandover()
      Kit.registerFonts()
      Q2NativeApp.main()
    }
  }
}

@MainActor
enum Q2NativeRender {
  static func run(into folder: URL) {
    NSApplication.shared.setActivationPolicy(.prohibited)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard Kit.registerFonts() else { fail("the display face (\(Kit.displayFont)) is not in \(Kit.resources.path)/Fonts") }

    let q2Home = "~/Library/Application Support/Quakes on Mac/quake2-native/home"
    let homeCfg = "\(q2Home)/baseq2"
    let depotDir = "~/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2320/depot_2321"
    let bottleDir = "~/Library/Application Support/Quakes on Mac/bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake 2"

    let empty: [String: String] = [
      "ready": "0",
      "source": "",
      "data": "",
      "data_kind": "",
      "baseq2_ready": "0",
      "baseq2_paks": "0",
      "extras": "",
      "depot": "absent",
      "depot_dir": depotDir,
      "depot_paks": "0",
      "depot_bytes": "0",
      "depot_total": "3957274288",
      "depot_copied": "0",
      "depot_extras": "",
      "depot_extras_pending": "",
      "depot_removable": "0",
      "steam": "absent",
      "steam_dir": "",
      "steam_label": "",
      "steam_paks": "0",
      "steam_copied": "0",
      "folder_state": "none",
      "free": "absent",
      "free_bytes": "0",
      "free_total": "39015499",
      "home_dir": q2Home,
      "home_config_present": "no",
      "home_config_dir": homeCfg,
      "pref_fps": "240",
      "pref_metal_hud": "0",
      "pref_skip_launcher": "0",
      "pref_debug_logging": "0",
      "busy": "",
    ]

    let readyDepot = empty.merging([
      "ready": "1",
      "source": "depot",
      "data_kind": "full",
      "baseq2_ready": "1",
      "baseq2_paks": "3",
      "in_use_path": depotDir,
      "in_use_label": "Steam (macOS)",
      "depot": "found",
      "depot_paks": "3",
      "depot_copied": "1",
      "depot_removable": "1",
    ]) { $1 }

    let readyWithExtras = readyDepot.merging([
      "extras": "rogue xatrix ctf",
      "depot_extras": "rogue xatrix ctf",
    ]) { $1 }

    let extrasFound = readyDepot.merging([
      "extras": "",
      "depot_extras": "rogue xatrix ctf",
    ]) { $1 }

    let existingInstallFound = empty.merging([
      "steam": "found",
      "steam_dir": bottleDir,
      "steam_label": "Steam (Quakes on Mac bottle)",
      "steam_paks": "3",
      "detected_config_dir": "\(bottleDir)/baseq2",
      "detected_config_label": "Steam (Quakes on Mac bottle)",
      "detected_config_count": "2",
    ]) { $1 }

    let freeDemoDownloading = empty.merging([
      "free": "downloading",
      "free_bytes": "19500000",
      "free_total": "39015499",
      "busy": "use-free",
    ]) { $1 }

    let readyDebugAndConfig = readyWithExtras.merging([
      "home_config_present": "yes",
      "imported_config_from": "\(bottleDir)/baseq2",
      "detected_config_dir": "\(bottleDir)/baseq2",
      "detected_config_label": "Steam (Quakes on Mac bottle)",
      "detected_config_count": "2",
      "pref_fps": "0",
      "pref_metal_hud": "1",
      "pref_skip_launcher": "1",
      "pref_debug_logging": "1",
    ]) { $1 }

    let copyingDepot = empty.merging([
      "import_bytes": "124000000",
      "import_total": "206500000",
      "busy": "use-depot",
    ]) { $1 }

    let watchingSnap = Q2NativeDepotSnapshot(
      depotExists: true,
      totalBytes: 192_000_000,
      hasTempFiles: false,
      stable: false,
      extrasComplete: ["rogue"],
      extrasPending: ["xatrix"],
      extrasBytes: 112_000_000,
      packs: [.verified, .verified, .incomplete]
    )

    let readySnap = Q2NativeDepotSnapshot(
      depotExists: true,
      totalBytes: 206_500_000,
      hasTempFiles: false,
      stable: true,
      extrasComplete: ["rogue", "xatrix", "ctf"],
      extrasPending: [],
      extrasBytes: 225_000_000,
      packs: [.verified, .verified, .verified]
    )

    let samplePatchNotes = LauncherReleasesModel(
      state: .loaded(entries: [
        LauncherReleaseEntry(
          id: "quake2-v1.0.1",
          tagName: "quake2-v1.0.1",
          version: "1.0.1",
          title: "Quake II 1.0.1",
          badge: .available,
          url: LauncherProfile.q2.releasesFallbackURL,
          blocks: LauncherReleaseMarkdownParser.parse(
            "- Find Drop Slugs, Q2Stats and Q2Servers in Social.\n- See your FPS cap and active preset before launching Quake II.\n- Read patch notes before installing an update."
          )
        ),
        LauncherReleaseEntry(
          id: "quake2-v1.0.0",
          tagName: "quake2-v1.0.0",
          version: "1.0.0",
          title: "Quake II 1.0.0",
          badge: .installed,
          url: LauncherProfile.q2.releasesFallbackURL,
          blocks: LauncherReleaseMarkdownParser.parse(
            "- Import Quake II from Steam or an existing folder.\n- Play the free 1998 demo or import Ground Zero, The Reckoning and CTF.\n- Run Q2PRO natively on Apple silicon.\n- Set the frame cap to 240, 125 FPS or Uncapped."
          )
        ),
      ]),
      installedVersion: "1.0.0",
      offeredVersion: "1.0.1",
      githubURL: LauncherProfile.q2.releasesFallbackURL
    )

    typealias M = Q2NativeOnboardingModel
    let readyDepotModel = M(status: readyDepot.merging(["home_config_present": "yes", "pref_config_preset": "default"]) { $1 }, choice: .depot, phase: .choices, steamApp: .running, autoCloned: true, openedOn: .depot)
    let readyExtrasModel = M(status: readyWithExtras, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot)
    let readyConfigModel = M(status: readyDebugAndConfig, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot)

    let states: [(String, Q2NativeOnboardingWindow)] = [
      ("q2n-1-first-launch-depot", Q2NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
      ("q2n-2-depot-guide-watching", Q2NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .depotGuide, steamApp: .running, depotSnapshot: watchingSnap, copiedFeedback: true)
      )),
      ("q2n-3-depot-guide-copying", Q2NativeOnboardingWindow(
        model: M(status: copyingDepot, choice: .depot, phase: .depotGuide, steamApp: .running, depotSnapshot: readySnap, using: true)
      )),
      ("q2n-4-ready-depot", Q2NativeOnboardingWindow(model: readyDepotModel)),
      ("q2n-5-ready-with-extras", Q2NativeOnboardingWindow(model: readyExtrasModel)),
      ("q2n-6-extras-found", Q2NativeOnboardingWindow(
        model: M(status: extrasFound, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot)
      )),
      ("q2n-7-existing-install-found", Q2NativeOnboardingWindow(
        model: M(status: existingInstallFound, choice: .steam, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
      ("q2n-8-folder-missing-pak", Q2NativeOnboardingWindow(
        model: M(status: empty.merging(["folder": "~/Downloads", "folder_state": "missing", "folder_message": "No Quake II files (baseq2/pak0.pak) in that folder."]) { $1 }, choice: .folder, phase: .choices, steamApp: .running),
        setupStep: .chooseSource
      )),
      ("q2n-9-steam-absent", Q2NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .choices, steamApp: .absent),
        setupStep: .steamAction
      )),
      ("q2n-10-free-demo-downloading", Q2NativeOnboardingWindow(
        model: M(status: freeDemoDownloading, choice: .free, phase: .choices, steamApp: .running)
      )),
      ("q2n-11-launch-options-debug-and-imported-config", Q2NativeOnboardingWindow(
        model: readyConfigModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "graphics")
      )),
      ("q2n-12-importing-and-problems", Q2NativeOnboardingWindow(
        model: M(status: existingInstallFound, choice: .steam, phase: .choices, steamApp: .absent, importingConfig: true, collectingLogs: true, problem: "Steam is not installed on this Mac. Install Steam first, then open Steam's console.", configProblem: "Config could not be imported.", prefsProblem: "Launch options could not be saved."),
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "config"),
        setupStep: .chooseSource
      )),
      ("q2n-13-config-applied", Q2NativeOnboardingWindow(
        model: M(status: readyDepot.merging(["home_config_present": "yes", "pref_config_preset": "starter"]) { $1 }, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot)
      )),
      ("q2n-14-welcome", Q2NativeOnboardingWindow(
        model: M(status: empty, choice: .depot, phase: .choices, steamApp: .running),
        setupStep: .welcome
      )),
      ("q2n-15-settings-config", Q2NativeOnboardingWindow(
        model: M(status: readyDepot.merging([
          "detected_config_dir": "\(bottleDir)/baseq2",
          "detected_config_label": "Steam (Quakes on Mac bottle)",
          "detected_config_count": "2",
        ]) { $1 }, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot),
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "config")
      )),
      ("q2n-16-settings-game", Q2NativeOnboardingWindow(
        model: M(status: extrasFound, choice: .depot, phase: .choices, steamApp: .running, openedOn: .depot),
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "game")
      )),
      ("q2n-17-settings-updates", Q2NativeOnboardingWindow(
        model: readyDepotModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "updates")
      )),
      ("q2n-18-settings-recovery", Q2NativeOnboardingWindow(
        model: readyDepotModel,
        navigation: LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "recovery")
      )),
      ("q2n-19-social", Q2NativeOnboardingWindow(
        model: readyDepotModel,
        navigation: LauncherNavigationState(activeDrawer: .social)
      )),
      ("q2n-20-legal", Q2NativeOnboardingWindow(
        model: readyDepotModel,
        navigation: LauncherNavigationState(activeDrawer: .legal)
      )),
      ("q2n-21-license-reader", Q2NativeOnboardingWindow(
        model: readyDepotModel,
        navigation: LauncherNavigationState(activeDrawer: .legal, selectedLicenseID: "gpl2")
      )),
      ("q2n-22-update-available", Q2NativeOnboardingWindow(
        model: readyDepotModel,
        offerVersion: "1.0.1",
        releases: samplePatchNotes
      )),
      ("q2n-23-patch-notes", Q2NativeOnboardingWindow(
        model: readyDepotModel,
        navigation: LauncherNavigationState(activeDrawer: .patchNotes),
        offerVersion: "1.0.1",
        releases: samplePatchNotes
      )),
    ]

    for (name, view) in states {
      KitPicture.write(
        view.frame(
          width: LauncherShellMetrics.referenceWidth,
          height: LauncherShellMetrics.referenceHeight
        ),
        background: LauncherProfile.q2.palette.base,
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
enum Q2NativeDrive {
  @MainActor
  private final class DriveState {
    var copied: [String] = []
    var openedURLs: [String] = []
    var openedSteamCount = 0
    var steamFailed: (@MainActor (String) -> Void)?
    var activatedCount = 0
    var steamState: Q2NativeOnboardingModel.SteamAppState = .running
    var looked = false
    var revealed: [String] = []
    var importDone = false
    var importOK = false
    var defaultsDone = false
    var defaultsOK = false
    var extrasDone = false
    var extrasOK = false
    var alertZip: String?
    var alertProblem: String?
    var alertCount = 0
    var collectDone = false
    var confirmAnswer = false
    var confirmCalls = 0
    var removeDone = false
    var removeOK = false
  }

  static func run(mode: String) -> Never {
    NSApplication.shared.setActivationPolicy(.prohibited)
    if mode == "skip-launcher" {
      runSkipLauncher()
    }

    let model = Q2NativeSetup.model()
    let state = DriveState()
    model.copyToClipboard = { state.copied.append($0) }
    model.openURL = { url in state.openedURLs.append(url.absoluteString); return true }
    model.openSteamApp = { state.openedSteamCount += 1; state.steamFailed = $0; return true }
    model.activateWindow = { state.activatedCount += 1 }
    model.probeSteamApp = { state.steamState }
    model.confirmRemoveDepot = {
      state.confirmCalls += 1
      return state.confirmAnswer
    }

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
      let baseq2 = depot.appendingPathComponent("baseq2")
      let rerelease = depot.appendingPathComponent("rerelease")
      let pak0Size: Int64 = {
        if let raw = ProcessInfo.processInfo.environment["Q2M_PAK0_FULL"], let n = Int64(raw), n > 0 { return n }
        return 256
      }()
      state.steamState = .running
      model.refreshSteamApp()

      model.startSteamDepotGuide()
      check("guide transitions to depotGuide", model.phase == .depotGuide)
      check("copied download_depot 2320 2321 command", state.copied == [Q2NativeArt.depotCommand] && model.copiedFeedback)
      check("opened steam://open/console", state.openedURLs == [Q2NativeArt.steamConsoleURL.absoluteString])

      check("absent depot waits", model.depotSnapshot.packRows.allSatisfy { $0.statusText == "Waiting" })
      try? FileManager.default.createDirectory(at: baseq2, withIntermediateDirectories: true)
      let lastPack = baseq2.appendingPathComponent("pak2.pak")
      try? Data().write(to: lastPack)
      check("empty file is downloading", wait(2, until: {
        model.depotSnapshot.packRows.last?.statusText == "Downloading"
      }))
      try? FileManager.default.removeItem(at: lastPack)
      writePack(baseq2.appendingPathComponent("pak0.pak"), size: pak0Size, validDirectory: true)
      writePack(baseq2.appendingPathComponent("pak1.pak"), size: 256, validDirectory: true)
      _ = wait(LauncherWatchTiming.current.settle, until: { model.autoCloned || model.using })
      check("partial depot has no failed rows", !model.depotSnapshot.packRows.contains { $0.state == .failed })
      check("partial depot (pak0..pak1) does not trigger import", !model.autoCloned && !model.using && model.phase == .depotGuide)

      try? Data(repeating: 42, count: 256).write(to: lastPack)
      check("newly written pack waits for stability", wait(2, until: {
        model.depotSnapshot.packs.last == .invalid && model.depotSnapshot.packRows.last?.statusText == "Downloading"
      }))
      check("unchanged corrupt pack fails validation", wait(3, until: {
        model.depotSnapshot.packRows.last?.statusText == "Invalid"
      }))
      let downloadingURL = baseq2.appendingPathComponent("pak2.pak.downloading")
      FileManager.default.createFile(atPath: downloadingURL.path, contents: Data([1, 2, 3, 4]))
      check("temporary file suppresses failure", wait(2, until: {
        model.depotSnapshot.hasTempFiles && model.depotSnapshot.packRows.last?.statusText == "Downloading"
      }))
      try? FileManager.default.removeItem(at: downloadingURL)
      writePack(baseq2.appendingPathComponent("pak2.pak"), size: 256, validDirectory: false)
      _ = wait(LauncherWatchTiming.current.settle, until: { model.autoCloned || model.using })
      check("preallocated pack is still downloading", model.depotSnapshot.packRows.last?.statusText == "Downloading")
      check("preallocated pak2.pak (zero directory) does not trigger import", !model.autoCloned && !model.using && model.phase == .depotGuide)

      writePack(baseq2.appendingPathComponent("pak2.pak"), size: 256, validDirectory: true)
      FileManager.default.createFile(atPath: downloadingURL.path, contents: Data([1, 2, 3, 4]))
      _ = wait(LauncherWatchTiming.current.settle, until: { model.autoCloned || model.using })
      check("baseq2/.downloading temp file blocks import", !model.autoCloned && !model.using && model.phase == .depotGuide)
      check("activateWindow not called while waiting in depotGuide", state.activatedCount == 0)

      try? FileManager.default.createDirectory(at: rerelease, withIntermediateDirectories: true)
      FileManager.default.createFile(atPath: rerelease.appendingPathComponent("big.pak.downloading").path, contents: Data([1, 2, 3, 4]))
      try? FileManager.default.removeItem(at: downloadingURL)
      let cloned = wait(15, until: { model.autoCloned && model.readyOn == .depot && model.phase == .choices })
      check("live watcher ignores rerelease/.downloading and auto-imports once baseq2 stabilizes", cloned)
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
      check("openGetSteam opens Steam download URL", state.openedURLs.last == Q2NativeArt.getSteamURL.absoluteString)

      print(failures == 0 ? "q2-native watch: all hold" : "q2-native watch: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "extras" {
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      let depot = model.depotURL
      let xatrix = depot.appendingPathComponent("xatrix")
      try? FileManager.default.createDirectory(at: xatrix, withIntermediateDirectories: true)
      writePack(xatrix.appendingPathComponent("pak0.pak"), size: 256, validDirectory: false)
      model.refresh()
      let sawPending = wait(10, until: { model.pendingExtrasToDownload.contains("xatrix") && model.availableExtrasToImport.isEmpty })
      check("pending xatrix shows in pendingExtrasToDownload and not available", sawPending && model.showExpansionsRow)

      writePack(xatrix.appendingPathComponent("pak0.pak"), size: 256, validDirectory: true)
      model.refresh()
      let sawAvailable = wait(10, until: { model.availableExtrasToImport.contains("xatrix") })
      check("completed xatrix exposes Import row", sawAvailable)

      model.importExtras { ok in
        state.extrasOK = ok
        state.extrasDone = true
      }
      _ = wait(15, until: { state.extrasDone })
      check("importExtras succeeds and status.extras contains xatrix",
            state.extrasDone && state.extrasOK && model.problem == nil && model.installedExtras.contains("xatrix"))

      print(failures == 0 ? "q2-native extras: all hold" : "q2-native extras: \(failures) FAILED")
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

    if mode == "free" {
      model.startFreeDemo()
      _ = wait(30, until: { model.problem != nil })
      print("not handed over: \(model.problem ?? "nothing happened in 30 s")")
      exit(3)
    }

    if mode == "launch-options" {
      let env = ProcessInfo.processInfo.environment
      let wantHUD = (env["FIRSTSTART_METAL_HUD"] ?? "1") == "1"
      let wantFPS = Q2NativeFrameCap(rawValue: env["FIRSTSTART_FPS"] ?? "0") ?? .uncapped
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

    if mode == "config" {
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
      model.openGameFolder()
      check("Open Game Folder invokes revealFolder hook for home_dir",
            model.homeDir != nil && state.revealed.last == model.homeDir && model.problem == nil)

      model.importDetectedConfig { ok in
        state.importOK = ok
        state.importDone = true
      }
      _ = wait(15, until: { state.importDone })
      check("explicit importDetectedConfig succeeds", state.importDone && state.importOK && model.configProblem == nil)
      check("status reflects imported config after explicit import",
            model.homeConfigPresent && model.importedConfigFrom != nil)

      for preset in Q2NativePreset.allCases + [.starter] {
        state.defaultsDone = false
        model.applyDefaults(preset) { ok in
          state.defaultsOK = ok
          state.defaultsDone = true
        }
        check("applying \(preset.name)", model.applyingPreset == preset)
        _ = wait(15, until: { state.defaultsDone })
        check("\(preset.name) succeeds and sets notice",
              state.defaultsDone && state.defaultsOK && model.configProblem == nil &&
              model.applyingPreset == nil && model.activePreset == preset && model.configNotice == "\(preset.name) applied")
      }

      print(failures == 0 ? "q2-native config: all hold" : "q2-native config: \(failures) FAILED")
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
      print(failures == 0 ? "q2-native collect-logs: all hold" : "q2-native collect-logs: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "remove-depot" {
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      check("starts with depot_removable=1", model.depotRemovable)

      state.confirmAnswer = false
      state.removeDone = false
      state.removeOK = true
      model.removeDepotDownload { ok in
        state.removeOK = ok
        state.removeDone = true
      }
      _ = wait(5, until: { state.removeDone })
      check("cancel leaves depot removable",
            state.confirmCalls == 1 && state.removeDone && !state.removeOK && model.depotRemovable)

      state.confirmAnswer = true
      state.removeDone = false
      state.removeOK = false
      model.removeDepotDownload { ok in
        state.removeOK = ok
        state.removeDone = true
      }
      _ = wait(15, until: { state.removeDone })
      check("confirm moves depot and clears depot_removable",
            state.confirmCalls == 2 && state.removeDone && state.removeOK && !model.depotRemovable && model.problem == nil)

      print(failures == 0 ? "q2-native remove-depot: all hold" : "q2-native remove-depot: \(failures) FAILED")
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

    print("q2-native drive mode is watch, extras, folder, free, play, launch-options, config, collect-logs, remove-depot, or skip-launcher")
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
      "pref_debug_logging": "1",
    ]
    let fps125Skip = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "125",
      "pref_debug_logging": "0",
    ]
    let invalidFPSSkip = [
      "ready": "1",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "300",
      "pref_debug_logging": "0",
    ]
    let readyNoSkip = [
      "ready": "1",
      "pref_skip_launcher": "0",
      "pref_metal_hud": "1",
      "pref_fps": "240",
      "pref_debug_logging": "0",
    ]
    let missingDataSkip = [
      "ready": "0",
      "pref_skip_launcher": "1",
      "pref_metal_hud": "0",
      "pref_fps": "240",
      "pref_debug_logging": "0",
    ]

    check("skip_launcher=0 shows window",
          Q2NativeFastPath.evaluate(status: readyNoSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "skip_launcher disabled"))
    check("missing game files shows window even when skip_launcher=1",
          Q2NativeFastPath.evaluate(status: missingDataSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "game files not ready"))
    check("Option held overrides skip_launcher=1",
          Q2NativeFastPath.evaluate(status: readySkip, optionHeld: true, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "option held"))
    check("pending update overrides skip_launcher=1",
          Q2NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: true, launchedByAppLauncher: true) == .showWindow(reason: "update pending"))
    check("standalone launch without launcher shows window",
          Q2NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: false) == .showWindow(reason: "not launched by launcher"))
    check("skip_launcher=1 with ready files hands over with saved HUD, uncapped fps, and debug logging",
          Q2NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: true, frameCap: .uncapped, debugLogging: true))
    check("skip_launcher=1 honours saved pref_fps=125",
          Q2NativeFastPath.evaluate(status: fps125Skip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: false, frameCap: .fps125, debugLogging: false))
    check("skip_launcher=1 clamps invalid legacy pref_fps=300 to 240",
          Q2NativeFastPath.evaluate(status: invalidFPSSkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: false, frameCap: .fps240, debugLogging: false))

    check("launchArguments formats r_maxfps 240",
          Q2NativeOnboardingModel.launchArguments(frameCap: .fps240, debugLogging: false) == "+set r_maxfps 240")
    check("launchArguments appends developer 1 when debug logging is enabled",
          Q2NativeOnboardingModel.launchArguments(frameCap: .uncapped, debugLogging: true) == "+set r_maxfps 0 +set developer 1")

    let tmpMarkerDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("q2n-update-marker-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(at: tmpMarkerDir)
    try? FileManager.default.createDirectory(at: tmpMarkerDir, withIntermediateDirectories: true)
    let updateMarker = tmpMarkerDir.appendingPathComponent("quake2-native.available")
    try? "1.0.1\n".write(to: updateMarker, atomically: true, encoding: .utf8)
    let prevMarker = ProcessInfo.processInfo.environment["QOM_UPDATE_AVAILABLE"]
    setenv("QOM_UPDATE_AVAILABLE", updateMarker.path, 1)
    Q2NativeUpdates.state.offerDismissed = false
    check("Q2NativeUpdates reads pending marker without deleting it and exposes offer",
          Q2NativeUpdates.availableVersion == "1.0.1" &&
            Q2NativeUpdates.hasPendingOffer &&
            FileManager.default.fileExists(atPath: updateMarker.path))
    Q2NativeUpdates.dismissOffer()
    check("Q2NativeUpdates.dismissOffer hides offer while preserving marker file",
          !Q2NativeUpdates.hasPendingOffer &&
            Q2NativeUpdates.availableVersion == "1.0.1" &&
            FileManager.default.fileExists(atPath: updateMarker.path))
    Q2NativeUpdates.state.offerDismissed = false
    if let prevMarker {
      setenv("QOM_UPDATE_AVAILABLE", prevMarker, 1)
    } else {
      unsetenv("QOM_UPDATE_AVAILABLE")
    }
    try? FileManager.default.removeItem(at: tmpMarkerDir)

    let env = ProcessInfo.processInfo.environment
    if failures == 0, env["FIRSTSTART_SKIP_EXEC"] == "1" {
      let optionHeld = env["FIRSTSTART_OPTION_HELD"] == "1"
      let updatePending = env["FIRSTSTART_UPDATE_PENDING"] == "1"
      let expectNoExec = optionHeld || updatePending || env["FIRSTSTART_EXPECT_NO_EXEC"] == "1"
      fflush(stdout)
      Q2NativeFastPath.tryImmediateHandover(optionHeld: optionHeld, updatePending: updatePending)
      if expectNoExec {
        print("ok    fast-path did not exec when guarded")
        exit(0)
      }
      print("FAIL  fast-path did not exec launcher")
      exit(3)
    }

    print(failures == 0 ? "q2-native skip-launcher: all hold" : "q2-native skip-launcher: \(failures) FAILED")
    exit(failures == 0 ? 0 : 5)
  }

  private static func writePack(_ url: URL, size: Int64, validDirectory: Bool) {
    let total = max(size, 140)
    let dirofs = UInt32(total - 128)
    let dirlen: UInt32 = 128
    var buf = Data(repeating: 0, count: Int(total))
    buf[0] = 0x50; buf[1] = 0x41; buf[2] = 0x43; buf[3] = 0x4B
    writeUInt32LE(dirofs, into: &buf, at: 4)
    writeUInt32LE(dirlen, into: &buf, at: 8)
    if validDirectory {
      let entries: [(String, UInt32, UInt32)] = [("pics/a.pcx", 12, 4), ("pics/b.pcx", 16, 4)]
      for (idx, entry) in entries.enumerated() {
        let base = Int(dirofs) + idx * 64
        for (j, b) in entry.0.utf8.enumerated() where j < 56 {
          buf[base + j] = b
        }
        writeUInt32LE(entry.1, into: &buf, at: base + 56)
        writeUInt32LE(entry.2, into: &buf, at: base + 60)
      }
    }
    try? buf.write(to: url, options: .atomic)
  }

  private static func writeUInt32LE(_ value: UInt32, into data: inout Data, at offset: Int) {
    data[offset] = UInt8(value & 0xFF)
    data[offset + 1] = UInt8((value >> 8) & 0xFF)
    data[offset + 2] = UInt8((value >> 16) & 0xFF)
    data[offset + 3] = UInt8((value >> 24) & 0xFF)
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
