import AppKit

@main
enum GalleryMain {
  @MainActor static func main() throws {
    let arguments = CommandLine.arguments
    let folder = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : ".")
    NSApplication.shared.setActivationPolicy(.prohibited)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    guard Kit.registerFonts() else {
      FileHandle.standardError.write(Data("the display face (\(Kit.displayFont)) is not in \(Kit.resources.path)/Fonts\n".utf8))
      exit(1)
    }
    for theme in Theme.all {
      KitPicture.write(Gallery(theme: theme), background: theme.bg, to: folder.appendingPathComponent("kit-\(theme.id).png"))
    }
    KitPicture.finish()
    print("rendered \(Theme.all.count) sheets into \(folder.path)")
  }
}
