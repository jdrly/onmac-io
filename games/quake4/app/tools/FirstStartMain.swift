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

  static var isQ4Native: Bool { config().gameID == Q4NativeArt.gameID }

  static func model() -> FirstStartModel {
    let cfg = config()
    let game = NativeGame.named(cfg.gameID) ?? .quake
    let model = FirstStartModel(game: game, script: cfg.script, backend: cfg.backend)
    if cfg.script == nil { model.problem = "This copy of \(game.name) has no first-start.conf: the window cannot fetch anything." }
    return model
  }

  static func q4NativeModel() -> Q4NativeOnboardingModel {
    let cfg = config()
    let model = Q4NativeOnboardingModel(script: cfg.script)
    if cfg.script == nil { model.problem = "This copy of \(Q4NativeArt.name) has no first-start.conf: the window cannot import files." }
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
  @StateObject private var model = FirstStartSetup.q4NativeModel()
  @ObservedObject private var updates = FirstStartUpdates.state

  var body: some Scene {
    Window(Q4NativeArt.name, id: "first-start") {
      Q4NativeOnboardingWindow(model: model)
        .launcherWindow()
        .containerBackground(LauncherProfile.q4.palette.base, for: .window)
        .preferredColorScheme(.dark)
        .onAppear {
          model.start()
          FirstStartUpdates.windowOpened()
        }
        .onDisappear { model.stop() }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: LauncherShellMetrics.referenceWidth, height: LauncherShellMetrics.referenceHeight)
    .windowResizability(.contentSize)
    .windowBackgroundDragBehavior(.enabled)
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandGroup(after: .appInfo) {
        Button("Check for Updates…") { FirstStartUpdates.checkNow() }
          .disabled(!FirstStartUpdates.hasFeed || updates.checking)
      }
    }
  }
}

@MainActor
enum Q4NativeFastPath {
  enum Decision: Equatable {
    case showWindow(reason: String)
    case handover(metalHUD: Bool, frameCap: Q4NativeFrameCap, debugLogging: Bool)
  }

  static func optionKeyHeld() -> Bool {
    CGEventSource.flagsState(.hidSystemState).contains(.maskAlternate)
  }

  static var updatePromptPending: Bool {
    FirstStartUpdates.broughtForAnUpdate ||
      (FirstStartUpdates.marker.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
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

  static func readStatusSync(script: URL, environment: [String: String]) -> [String: String] {
    let result = runScriptSync(script: script, arguments: ["source"], environment: environment)
    guard result.code == 0 else { return [:] }
    return Backend.values(result.output)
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
    let frameCap = Q4NativeFrameCap(rawValue: status["pref_fps"] ?? "") ?? .fps240
    let debugLogging = status["pref_debug_logging"] == "1"
    return .handover(metalHUD: metalHUD, frameCap: frameCap, debugLogging: debugLogging)
  }

  static func isSkipLauncherEnabled(script: URL, environment: [String: String]) -> Bool {
    if let q4Work = environment["Q4M_WORK"], !q4Work.isEmpty {
      let prefsURL = URL(fileURLWithPath: q4Work).appendingPathComponent("prefs.conf")
      guard let contents = try? String(contentsOf: prefsURL, encoding: .utf8) else { return false }
      return Backend.values(contents)["skip_launcher"] == "1"
    }
    let result = runScriptSync(script: script, arguments: ["prefs", "get", "skip_launcher"], environment: environment)
    guard result.code == 0 else { return true }
    return result.output.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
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
    Q4NativeOnboardingModel.applyLaunchEnvironment(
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
      if FirstStartSetup.isQ4Native {
        Q4NativeFastPath.tryImmediateHandover()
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

    let art = LauncherProfile.q4.artwork
    for file in [art.backgroundResource, art.logoResource] where Kit.art(file) == nil {
      fail("\(file) is not in \(Kit.resources.path)/Art")
    }
    let homeCfg = "/Users/you/Library/Application Support/Quakes on Mac/games/quake4/home/baseoq4"
    let depotDir = "/Users/you/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2210"
    let crossoverDir = "/Users/you/Library/Application Support/CrossOver/Bottles/Steam/drive_c/Program Files (x86)/Steam/steamapps/common/Quake 4"
    let empty = [
      "ready": "0",
      "source": "",
      "depot": "absent",
      "depot_dir": depotDir,
      "steam": "absent",
      "folder_state": "none",
      "home_config_present": "no",
      "home_config_dir": homeCfg,
      "starter_config_applied": "0",
      "openq4_commit": "846507f8",
      "bundle_source_dir": "/Applications/Quake 4 Native.app/Contents/Resources/source",
      "pref_metal_hud": "0",
      "pref_fps": "240",
      "pref_skip_launcher": "0",
      "pref_debug_logging": "0",
      "busy": "",
    ]
    let readyDepot = empty.merging([
      "ready": "1",
      "source": "depot",
      "data": "/Users/you/Library/Application Support/Quakes on Mac/games/quake4/data/current",
      "in_use_path": depotDir,
      "in_use_label": "Steam (macOS)",
      "depot": "found",
      "depot_copied": "1",
      "data_lang_pak": "1",
    ]) { $1 }
    let readyDebug = readyDepot.merging([
      "home_config_present": "yes",
      "imported_config_from": "\(crossoverDir)/q4base",
      "pref_metal_hud": "1",
      "pref_fps": "240",
      "pref_skip_launcher": "1",
      "pref_debug_logging": "1",
    ]) { $1 }
    let readyStarter = readyDepot.merging([
      "home_config_present": "yes",
      "starter_config_applied": "1",
    ]) { $1 }
    let bottle = empty.merging([
      "steam": "found",
      "steam_dir": crossoverDir,
      "bottle_source": "CrossOver (Steam)",
      "detected_config_dir": "\(crossoverDir)/q4base",
      "detected_config_label": "CrossOver (Steam)",
      "detected_config_count": "2",
    ]) { $1 }
    let watchingSnap = Q4NativeDepotSnapshot(
      depotExists: true,
      corePaksFound: 14,
      corePaksValid: 14,
      coreBytes: 1_850_000_000,
      coreStable: false,
      langPakName: "zpak_english.pk4",
      langBytes: 240_000_000,
      langValid: false,
      langStable: false,
      hasTempFiles: false,
      coreOnlyStableSeconds: 0
    )
    typealias Q4 = Q4NativeOnboardingModel
    let ready = Q4(status: readyDebug)
    let menu = LauncherNavigationState(activeDrawer: .settings, selectedSettingsTabID: "graphics")
    menu.settingsMenuID = "fps"
    let language = Q4NativeDepotSnapshot(depotExists: true, corePaksFound: 22, corePaksValid: 22,
                                          coreStable: true, coreOnlyStableSeconds: 12)
    let link = LauncherProfile.q4.releasesFallbackURL
    let notes = LauncherReleasesModel(state: .loaded(entries: [
      .init(id: "2", tagName: "quake4-v1.0.1", version: "1.0.1", title: "Quake 4 update", badge: .available,
            url: link, blocks: LauncherReleaseMarkdownParser.parse("## Steam\n- Retry a download after an import fails.")),
      .init(id: "1", tagName: "quake4-v1.0.0", version: "1.0.0", title: "Quake 4", badge: .installed,
            url: link, blocks: LauncherReleaseMarkdownParser.parse("## Launcher\n- Steam and folder setup")),
    ]), installedVersion: "1.0.0", offeredVersion: "1.0.1", githubURL: link)
    var states: [(String, Q4NativeOnboardingWindow)] = [
      ("welcome", .init(model: Q4(status: empty))),
      ("setup", .init(model: Q4(status: empty), choosing: true)),
      ("guide", .init(model: Q4(status: empty, phase: .depotGuide, depotSnapshot: watchingSnap, copiedTarget: .core))),
      ("language", .init(model: Q4(status: empty, phase: .depotGuide, depotSnapshot: language))),
      ("menu", .init(model: ready, navigation: menu)),
      ("ready", .init(model: Q4(status: readyDepot))),
      ("bottle", .init(model: Q4(status: bottle, choice: .steam), choosing: true)),
      ("folder", .init(model: Q4(status: empty, choice: .folder), choosing: true)),
      ("import", .init(model: Q4(status: empty, using: true))),
      ("legal", .init(model: ready, navigation: .init(activeDrawer: .legal))),
      ("license", .init(model: ready, navigation: .init(activeDrawer: .legal, selectedLicenseID: "launcher-kit-MIT.txt"))),
      ("social", .init(model: ready, navigation: .init(activeDrawer: .social))),
      ("offer", .init(model: ready, releases: notes)),
      ("notes", .init(model: ready, navigation: .init(activeDrawer: .patchNotes), releases: notes)),
      ("starter", .init(model: Q4(status: readyStarter), navigation: .init(activeDrawer: .settings, selectedSettingsTabID: "config"))),
    ]
    for tab in ["graphics", "config", "game", "updates", "recovery"] {
      states.append((tab, .init(model: ready, navigation: .init(activeDrawer: .settings, selectedSettingsTabID: tab))))
    }
    for (name, view) in states {
      KitPicture.write(
        view.frame(width: LauncherShellMetrics.referenceWidth, height: LauncherShellMetrics.referenceHeight),
        background: LauncherProfile.q4.palette.base, to: folder.appendingPathComponent("q4-\(name).png")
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
enum FirstStartDrive {
  static func run(source name: String) {
    NSApplication.shared.setActivationPolicy(.prohibited)
    if name == "update-offer" {
      FirstStartUpdates.windowOpened()
      let state = FirstStartUpdates.state
      guard state.showOffer, wait(10, until: { !state.checking }) else { exit(5) }
      guard state.showOffer == (state.offeredVersion != nil) else { exit(6) }
      state.offerDismissed = true
      guard !state.showOffer else { exit(7) }
      print(state.offeredVersion ?? "none")
      exit(0)
    }
    if FirstStartSetup.isQ4Native {
      runQ4Native(mode: name)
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
      fflush(nil)   // (the exec that follows takes what is still in the buffer with it)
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

  private static func runQ4Native(mode: String) -> Never {
    if mode == "skip-launcher" {
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      let readySkip = [
        "ready": "1",
        "pref_skip_launcher": "1",
        "pref_metal_hud": "1",
        "pref_fps": "240",
        "pref_debug_logging": "1",
      ]
      let readyUncapped = [
        "ready": "1",
        "pref_skip_launcher": "1",
        "pref_metal_hud": "0",
        "pref_fps": "uncapped",
        "pref_debug_logging": "0",
      ]
      let missingData = [
        "ready": "0",
        "pref_skip_launcher": "1",
        "pref_debug_logging": "0",
      ]
      check("skip_launcher=1 with ready files defaults to 240 fps and debug logging handover",
            Q4NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: true, frameCap: .fps240, debugLogging: true))
      check("skip_launcher=1 with uncapped and debug off hands over cleanly",
            Q4NativeFastPath.evaluate(status: readyUncapped, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .handover(metalHUD: false, frameCap: .uncapped, debugLogging: false))
      check("missing files shows window even when skip_launcher=1",
            Q4NativeFastPath.evaluate(status: missingData, optionHeld: false, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "game files not ready"))
      check("Option held overrides skip_launcher=1",
            Q4NativeFastPath.evaluate(status: readySkip, optionHeld: true, updatePending: false, launchedByAppLauncher: true) == .showWindow(reason: "option held"))
      check("pending update overrides skip_launcher=1",
            Q4NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: true, launchedByAppLauncher: true) == .showWindow(reason: "update pending"))
      check("standalone launch without applauncher shows window",
            Q4NativeFastPath.evaluate(status: readySkip, optionHeld: false, updatePending: false, launchedByAppLauncher: false) == .showWindow(reason: "not launched by applauncher"))

      let env = ProcessInfo.processInfo.environment
      if failures == 0, env["FIRSTSTART_SKIP_EXEC"] == "1" {
        let optionHeld = env["FIRSTSTART_OPTION_HELD"] == "1"
        let updatePending = env["FIRSTSTART_UPDATE_PENDING"] == "1"
        let expectNoExec = optionHeld || updatePending || env["FIRSTSTART_EXPECT_NO_EXEC"] == "1"
        fflush(nil)
        Q4NativeFastPath.tryImmediateHandover(optionHeld: optionHeld, updatePending: updatePending)
        if expectNoExec {
          print("ok    fast-path did not exec when guarded")
          exit(0)
        }
        print("FAIL  fast-path did not exec applauncher")
        exit(3)
      }

      print(failures == 0 ? "q4-native skip-launcher: all hold" : "q4-native skip-launcher: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    let model = FirstStartSetup.q4NativeModel()
    var copied: [String] = []
    var openedURLs: [String] = []
    var activatedCount = 0
    model.copyToClipboard = { copied.append($0) }
    model.openURL = { url in openedURLs.append(url.absoluteString); return true }
    model.openSteamApp = { true }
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
      let coreDir = depot.appendingPathComponent("depot_2211/q4base")
      let langDir = depot.appendingPathComponent("depot_2213/q4base")
      model.probeSteamApp = { .running }
      model.refreshSteamApp()

      model.startSteamDepotGuide()
      check("guide transitions to depotGuide phase", model.phase == .depotGuide)
      check("copied core download_depot command", copied == [Q4NativeArt.depotCoreCommand] && model.copiedTarget == .core)
      check("opened steam://open/console", openedURLs == [Q4NativeArt.steamConsoleURL.absoluteString])
      check("activateWindow not called while waiting in depotGuide", activatedCount == 0)

      check("absent depot is waiting", model.depotSnapshot.checks.allSatisfy { $0.state == .pending })
      model.cancelDepotGuide()
      check("cancelDepotGuide returns to choices and calls activateWindow", model.phase == .choices && model.problem == nil && activatedCount == 1)

      model.startSteamDepotGuide()
      try? FileManager.default.createDirectory(at: coreDir, withIntermediateDirectories: true)
      try? FileManager.default.createDirectory(at: langDir, withIntermediateDirectories: true)
      check("empty depot is waiting", wait(3) { model.depotSnapshot.depotExists } &&
            model.depotSnapshot.checks.allSatisfy { $0.state == .pending })
      func writeZip(_ url: URL) {
        var bytes = Data([0x50, 0x4B, 0x03, 0x04])
        bytes.append(Data(repeating: 0, count: 22))
        var eocd = Data(repeating: 0, count: 22)
        eocd[0] = 0x50; eocd[1] = 0x4B; eocd[2] = 0x05; eocd[3] = 0x06
        bytes.append(eocd)
        FileManager.default.createFile(atPath: url.path, contents: bytes)
      }
      let first = coreDir.appendingPathComponent("pak001.pk4")
      func noFailures() -> Bool { !model.depotSnapshot.checks.contains { $0.state == .failed } }
      try? Data().write(to: first)
      check("empty file is pending", wait(3) { model.depotSnapshot.corePaksFound == 1 } && noFailures())
      try? Data(repeating: 1, count: 48).write(to: first)
      check("partial set cannot fail", !wait(1.6) { !noFailures() } && model.depotSnapshot.coreBytes == 48)
      for i in 2...Q4NativeArt.requiredCorePakCount {
        writeZip(coreDir.appendingPathComponent(String(format: "pak%03d.pk4", i)))
      }
      let langURL = langDir.appendingPathComponent("zpak_english.pk4")
      check("unstable core set is downloading", wait(3) { model.depotSnapshot.corePaksFound == 22 } && noFailures())
      check("stable damaged archive fails", wait(4) { model.depotSnapshot.checks.first?.state == .failed })
      var partial = Data([0x50, 0x4B, 0x03, 0x04])
      partial.append(Data(repeating: 0, count: 60))
      try? partial.write(to: first)
      check("unfinished ZIP clears error", wait(3) { model.depotSnapshot.coreBytes == 21 * 48 + 64 } &&
            !wait(1.6) { !noFailures() || model.using })
      writeZip(first)
      try? Data(repeating: 0, count: 48).write(to: langURL)
      check("stable damaged language pack fails", wait(4) { model.depotSnapshot.checks.last?.state == .failed })
      let partURL = langDir.appendingPathComponent("zpak_english.pk4.part")
      FileManager.default.createFile(atPath: partURL.path, contents: Data([1, 2, 3, 4]))
      check("temporary files clear errors", wait(3) { model.depotSnapshot.hasTempFiles } && noFailures())
      writeZip(langURL)
      _ = wait(1.5, until: { model.autoCloned || model.using })
      check(".part temp file blocks auto-clone", !model.autoCloned && !model.using && model.phase == .depotGuide && activatedCount == 1)

      try? FileManager.default.removeItem(at: partURL)
      if ProcessInfo.processInfo.environment["FIRSTSTART_RETRY"] == "1" {
        let failed = wait(10, until: { model.problem != nil })
        check("failed auto-import stays in guide", failed && !model.using && model.phase == .depotGuide)
        try? FileManager.default.removeItem(at: langURL)
        check("watcher follows changes after failed import", wait(3, until: { !model.depotSnapshot.langReady }))
        writeZip(langURL)
        check("retry waits for stable files", wait(5, until: { model.depotSnapshot.allReady && !model.using }))
        model.importDepotAvailable()
      }
      let cloned = wait(15, until: { model.autoCloned && model.readyOn == .depot && model.phase == .choices })
      check("live watcher auto-clones once 22 core paks + zpak_english.pk4 stabilize", cloned)
      check("activateWindow called when depot auto-import returns to choices", activatedCount == 2)
      check("no problem reported after auto-clone", model.problem == nil)

      try? FileManager.default.removeItem(at: langURL)
      model.startSteamDepotGuide()
      let coreOnlyReady = wait(10, until: { model.depotSnapshot.coreReady && !model.depotSnapshot.langReady })
      check("22 core paks without lang pak stays in depotGuide for manual import", coreOnlyReady && model.phase == .depotGuide && activatedCount == 2)
      model.importDepotAvailable()
      let manualImported = wait(15, until: { model.autoCloned && model.phase == .choices && !model.using })
      check("importDepotAvailable returns to choices and calls activateWindow", manualImported && activatedCount == 3 && model.problem == nil)
      print(failures == 0 ? "q4-native watch: all hold" : "q4-native watch: \(failures) FAILED")
      exit(failures == 0 ? 0 : 5)
    }

    if mode == "launch-options" {
      let env = ProcessInfo.processInfo.environment
      let wantHUD = (env["FIRSTSTART_METAL_HUD"] ?? "1") == "1"
      let wantFPS = Q4NativeFrameCap(rawValue: env["FIRSTSTART_FPS"] ?? "240") ?? .fps240
      let wantDebug = (env["FIRSTSTART_DEBUG_LOGGING"] ?? "0") == "1"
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
      fflush(nil)
      model.play()
      _ = wait(30, until: { model.problem != nil })
      print("not handed over: \(model.problem ?? "nothing happened in 30 s")")
      exit(3)
    }

    if mode == "config-import" {
      let env = ProcessInfo.processInfo.environment
      var failures = 0
      func check(_ what: String, _ holds: Bool) {
        print((holds ? "ok    " : "FAIL  ") + what)
        if !holds { failures += 1 }
      }
      var done = false
      var succeeded = false
      if let explicitPath = env["FIRSTSTART_CONFIG_PATH"], !explicitPath.isEmpty {
        model.importConfig(from: explicitPath) { ok in
          succeeded = ok
          done = true
        }
        guard wait(15, until: { done }) else {
          print("FAIL: config import timed out")
          exit(5)
        }
        guard succeeded, model.configProblem == nil, model.importedConfigFrom != nil, !model.starterConfigApplied else {
          print("FAIL: config import failed: \(model.configProblem ?? "no imported_config_from")")
          exit(5)
        }
        print("ok    q4-native config-import succeeded: \(model.importedConfigFrom ?? "")")
        exit(0)
      }
      if env["FIRSTSTART_STARTER_FAIL"] == "1" {
        var starterOK: Bool?
        model.applyStarterConfig { starterOK = $0 }
        check("failing Starter Config sets applyingStarter action", model.configAction == .applyingStarter)
        _ = wait(15, until: { starterOK != nil })
        check("failing Starter Config surfaces error and clears action",
              starterOK == false && model.configAction == nil &&
                (model.configProblem ?? "").contains("Quake 4 is running"))
        print(failures == 0 ? "q4-native starter-fail: all hold" : "q4-native starter-fail: \(failures) FAILED")
        exit(failures == 0 ? 0 : 5)
      }
      model.importDetectedConfig { ok in
        succeeded = ok
        done = true
      }
      _ = wait(15, until: { done })
      check("explicit importDetectedConfig succeeds", done && succeeded && model.configProblem == nil)
      check("status reflects imported config after explicit import",
            model.homeConfigPresent && model.importedConfigFrom != nil && !model.starterConfigApplied)
      var starterOK: Bool?
      model.applyStarterConfig { starterOK = $0 }
      check("Starter Config blocks simultaneous imports", model.configAction == .applyingStarter)
      model.importDetectedConfig { ok in check("concurrent import refused", !ok) }
      _ = wait(15, until: { starterOK != nil })
      check("Starter Config updates status, frame cap, and releases controls",
            starterOK == true && model.configAction == nil && model.configProblem == nil &&
              model.homeConfigPresent && model.importedConfigFrom == nil &&
              model.starterConfigApplied && model.frameCap == .fps240)
      print(failures == 0 ? "q4-native config-import: all hold" : "q4-native config-import: \(failures) FAILED")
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
      print(failures == 0 ? "q4-native collect-logs: all hold" : "q4-native collect-logs: \(failures) FAILED")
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
    print("q4-native drive mode is watch, launch-options, config-import, collect-logs, skip-launcher, or play")
    exit(64)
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
