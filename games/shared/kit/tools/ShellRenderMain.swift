import AppKit
import SwiftUI

@main
enum ShellRenderMain {
  @MainActor
  static func main() {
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
