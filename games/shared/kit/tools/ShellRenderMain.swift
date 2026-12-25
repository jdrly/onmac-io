import AppKit
import SwiftUI

@main
enum ShellRenderMain {
  @MainActor
  private static func checkChrome() {
    typealias Metrics = LauncherShellMetrics
    if #available(macOS 26, *) {
      enum Toolbar { case absent, initial, late }
      for toolbar in [Toolbar.absent, .initial, .late] {
        let window = NSWindow(
          contentRect: NSRect(x: 0, y: 0, width: Metrics.referenceWidth, height: Metrics.referenceHeight),
          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
          backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        if toolbar == .initial {
          window.toolbarStyle = .unified
          window.toolbar = NSToolbar(identifier: "Launcher")
        }
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        func frames() -> [NSRect] {
          window.contentView?.superview?.layoutSubtreeIfNeeded()
          return buttons.map { kind in
            let button = window.standardWindowButton(kind)!
            let rect = button.superview!.convert(button.frame, to: nil)
            return NSRect(x: rect.minX, y: window.frame.height - rect.maxY, width: rect.width, height: rect.height)
          }
        }
        let before = frames()[0]
        let host = NSHostingView(rootView: LauncherFixtures.makeRenderView(screen: .settingsGraphics).launcherWindow())
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        if toolbar == .late {
          window.toolbarStyle = .unified
          window.toolbar = NSToolbar(identifier: "Launcher")
          precondition(window.toolbar != nil)
          host.rootView = LauncherFixtures.makeRenderView(screen: .ready).launcherWindow()
          host.layoutSubtreeIfNeeded()
          RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        precondition(window.toolbar == nil, "Launcher toolbar still attached")
        let actual = frames()
        print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString) \(toolbar) close \(before) → buttons \(actual)")
        precondition(window.isMovableByWindowBackground && window.styleMask.contains([.resizable, .fullSizeContentView]))
        precondition(actual[0].minX <= 15 && actual[0].minY <= 15, "Inflated launcher title bar")
        let size = TrafficLights.diameter
        for (index, rect) in actual.enumerated() {
          let x = TrafficLights.inset + CGFloat(index) * (size + TrafficLights.gap)
          precondition(rect == NSRect(x: x, y: TrafficLights.inset, width: size, height: size))
        }
      }
    }
    precondition(Metrics.drawerRadius < Metrics.windowRadius)
    precondition(Metrics.drawerRadius == 12)
    precondition(Metrics.cardRadius <= Metrics.drawerRadius)
  }

  @MainActor
  static func main() {
    func menuWidth(_ groups: [[String]]) -> CGFloat {
      let sections = groups.enumerated().map { index, labels in
        let options = labels.map { LauncherMenuOption(id: $0, label: $0) }
        let row = LauncherSettingsRow(
          id: "menu", title: "Menu",
          kind: .menu(options: options, selectionID: labels[0], onSelect: { _ in })
        )
        return LauncherSettingsSection(id: String(index), title: "", rows: [row])
      }
      return LauncherSettingsTab(id: "test", title: "", symbolName: "", sections: sections).menuWidth
    }
    precondition(menuWidth([["154", "231", "308", "Uncapped"]]) == 122)
    let mods = menuWidth([["OSP"], ["CPMA", "CPMA 1.53 (16.9 MB)"]])
    precondition(mods > 122 && mods < 214)
    precondition(menuWidth([["OSP"], [String(repeating: "W", count: 40)]]) == 214)

    let arguments = CommandLine.arguments
    var folderPath = "."
    var profileFilter = "q1"

    var index = 1
    while index < arguments.count {
      let arg = arguments[index]
      if arg == "--profile", index + 1 < arguments.count {
        profileFilter = arguments[index + 1]
        index += 2
      } else if arg == "--render", index + 1 < arguments.count {
        folderPath = arguments[index + 1]
        index += 2
      } else {
        folderPath = arg
        index += 1
      }
    }

    let folder = URL(fileURLWithPath: folderPath)
    NSApplication.shared.setActivationPolicy(.prohibited)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    guard Kit.registerFonts() else {
      FileHandle.standardError.write(
        Data("the display face (\(Kit.displayFont)) is not in \(Kit.resources.path)/Fonts\n".utf8)
      )
      exit(1)
    }

    checkChrome()

    let profiles: [LauncherProfile]
    if profileFilter == "all" {
      profiles = LauncherProfile.allProfiles
    } else if let matched = LauncherProfile.allProfiles.first(where: { $0.key == profileFilter }) {
      profiles = [matched]
    } else {
      FileHandle.standardError.write(Data("unknown profile: \(profileFilter)\n".utf8))
      exit(64)
    }

    var rendered = 0
    for profile in profiles {
      let entries = profile.key == "q1" || profileFilter != "all"
        ? LauncherFixtures.renderCatalog(for: profile)
        : [
          (name: "shell-\(profile.key)-ready", view: LauncherFixtures.makeRenderView(profile: profile, screen: .ready)),
          (name: "shell-\(profile.key)-social", view: LauncherFixtures.makeRenderView(profile: profile, screen: .social)),
        ]
      for entry in entries {
        KitPicture.write(
          entry.view,
          background: profile.palette.base,
          to: folder.appendingPathComponent("\(entry.name).png")
        )
        rendered += 1
      }
    }

    print("rendered \(rendered) launcher shell screens into \(folder.path)")
  }
}
