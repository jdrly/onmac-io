import AppKit
import SwiftUI

@main
enum StandaloneConsumer {
  @MainActor
  static func main() async throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    precondition(Kit.registerFonts())
    let profile = LauncherProfile(
      key: "sample", gameID: nil, displayName: "Sample", releasePrefix: "v",
      repository: "example/sample", footerDomain: "example.org", footerAttribution: "Sample",
      legalDisclaimerTitle: "Sample", legalDisclaimerBody: "Standalone launcher",
      artwork: LauncherArtwork(
        backgroundResource: "background.png", logoResource: "logo.png",
        backgroundRect: .zero, logoBox: CGSize(width: 240, height: 56), logoCropRect: nil
      ),
      palette: EnvironmentValues().launcherPalette, discordLinks: [], websiteLinks: []
    )
    let result = try await BackendRunner.run(executableURL: URL(fileURLWithPath: "/usr/bin/true"))
    precondition(result.outcome == .exited(0))
    let modes = LauncherSegmentedControl(
      label: "Mode",
      options: [.init(id: 1, label: "Standard"), .init(id: 2, label: "Advanced")],
      selection: 1
    ) { _ in }
    let snapshot = LauncherSnapshot(
      stage: LauncherStageState(status: .init(label: "Ready"), header: .logo, pinnedContent: AnyView(modes)),
      actions: LauncherActionBar(primary: .button("Play") {}),
      settings: LauncherSettingsModel(tabs: []),
      legal: LauncherLegalModel(sectionTitle: "Sample", notices: []),
      releases: .github(profile: profile, offeredVersion: nil)
    )
    let shell = LauncherShellView(profile: profile, snapshot: snapshot, navigation: LauncherNavigationState())
    KitPicture.write(
      shell.frame(width: LauncherShellMetrics.referenceWidth, height: LauncherShellMetrics.referenceHeight),
      background: profile.palette.base, to: URL(fileURLWithPath: CommandLine.arguments[1])
    )
    KitPicture.finish()
  }
}
