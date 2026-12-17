import Foundation
import SwiftUI

enum LauncherShellMetrics {
  static let referenceWidth: CGFloat = 1100
  static let referenceHeight: CGFloat = 700
  static let minimumWidth: CGFloat = 760
  static let minimumHeight: CGFloat = 540

  static let stageX: CGFloat = 60
  static let stageWidth: CGFloat = 364
  static let statusY: CGFloat = 128
  static let statusHeight: CGFloat = 26
  static let headingY: CGFloat = 172
  static let logoY: CGFloat = 176
  static let bodyOffsetBelowLogo: CGFloat = 18
  static let summaryY: CGFloat = 269
  static let patchNotesButtonY: CGFloat = 336
  static let patchNotesButtonHeight: CGFloat = 36
  static let actionsY: CGFloat = 520
  static let actionsHeight: CGFloat = 52
  static let actionsGap: CGFloat = 10
  static let secondaryActionWidth: CGFloat = 112
  static let footerY: CGFloat = 648
  static let footerHeight: CGFloat = 32

  static let topUtilityY: CGFloat = 20
  static let topUtilityRightInset: CGFloat = 24
  static let topUtilitySize: CGFloat = 40
  static let topUtilityGap: CGFloat = 10

  static let drawerX: CGFloat = 576
  static let drawerY: CGFloat = 12
  static let drawerWidth: CGFloat = 512
  static let drawerHeight: CGFloat = 676
  static let drawerRadius: CGFloat = 28
  static let drawerMargin: CGFloat = 22
  static let drawerBodyWidth: CGFloat = 468
  static let drawerHeaderY: CGFloat = 15
  static let drawerHeaderHeight: CGFloat = 38
  static let drawerCloseSize: CGFloat = 30
  static let drawerFooterDividerY: CGFloat = 631
  static let drawerTabsX: CGFloat = 10
  static let drawerTabsY: CGFloat = 65
  static let drawerTabsWidth: CGFloat = 492
  static let drawerTabsHeight: CGFloat = 64
  static let drawerSettingsBodyY: CGFloat = 150
  static let drawerPlainBodyY: CGFloat = 88
  static let drawerSectionGap: CGFloat = 20
  static let drawerSectionHeaderGap: CGFloat = 9

  static let cardRadius: CGFloat = 16
  static let cardInset: CGFloat = 16
  static let rowMinHeight: CGFloat = 54
  static let settingsButtonHeight: CGFloat = 30
  static let settingsButtonHorizontalInset: CGFloat = 14
}

struct LauncherRGB: Equatable, Hashable, Sendable {
  let red: Double
  let green: Double
  let blue: Double

  init(hex: UInt32) {
    self.red = Double((hex >> 16) & 0xFF) / 255.0
    self.green = Double((hex >> 8) & 0xFF) / 255.0
    self.blue = Double(hex & 0xFF) / 255.0
  }

  func color(alpha: Double = 1.0) -> Color {
    Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
  }

  func color(alphaByte: UInt8) -> Color {
    color(alpha: Double(alphaByte) / 255.0)
  }
}

struct LauncherPalette: Equatable, Hashable, Sendable {
  let baseRGB: LauncherRGB
  let drawerTopRGB: LauncherRGB
  let drawerBottomRGB: LauncherRGB
  let textPrimary: Color
  let textMuted: Color
  let accent: Color
  let buttonTop: Color
  let buttonMid: Color
  let buttonBottom: Color
  let buttonText: Color
  let buttonStroke: Color
  let buttonShadow: Color
  let toggleOn: Color
  let good: Color
  let warning: Color
  let danger: Color
  let useExactQ1Overlays: Bool

  var base: Color { baseRGB.color() }

  func drawerTop(reduceTransparency: Bool) -> Color {
    drawerTopRGB.color(alphaByte: reduceTransparency ? 0xFC : 0xED)
  }

  func drawerBottom(reduceTransparency: Bool) -> Color {
    drawerBottomRGB.color(alphaByte: reduceTransparency ? 0xFA : 0xE8)
  }

  var horizontalOverlayStops: [Gradient.Stop] {
    if useExactQ1Overlays {
      return [
        .init(color: Color(rgba: 0x0E0A09F5), location: 0.00),
        .init(color: Color(rgba: 0x100D0AED), location: 0.26),
        .init(color: Color(rgba: 0x100D0ACF), location: 0.39),
        .init(color: Color(rgba: 0x100D0A31), location: 0.56),
        .init(color: Color(rgba: 0x100D0A00), location: 0.77),
      ]
    }
    return [
      .init(color: baseRGB.color(alphaByte: 0xF5), location: 0.00),
      .init(color: baseRGB.color(alphaByte: 0xED), location: 0.26),
      .init(color: baseRGB.color(alphaByte: 0xCF), location: 0.39),
      .init(color: baseRGB.color(alphaByte: 0x31), location: 0.56),
      .init(color: baseRGB.color(alphaByte: 0x00), location: 0.77),
    ]
  }

  var verticalOverlayStops: [Gradient.Stop] {
    if useExactQ1Overlays {
      return [
        .init(color: Color(rgba: 0x100B0948), location: 0.00),
        .init(color: Color(rgba: 0x100B0900), location: 0.20),
        .init(color: Color(rgba: 0x0F0B0800), location: 0.72),
        .init(color: Color(rgba: 0x100A09DE), location: 1.00),
      ]
    }
    return [
      .init(color: baseRGB.color(alphaByte: 0x48), location: 0.00),
      .init(color: baseRGB.color(alphaByte: 0x00), location: 0.20),
      .init(color: baseRGB.color(alphaByte: 0x00), location: 0.72),
      .init(color: baseRGB.color(alphaByte: 0xDE), location: 1.00),
    ]
  }

  func cardFill(increasedContrast: Bool) -> Color {
    Color(.sRGB, red: 1, green: 1, blue: 1, opacity: increasedContrast ? 0.11 : 0.063)
  }

  func cardBorder(increasedContrast: Bool) -> Color {
    Color(.sRGB, red: 1, green: 1, blue: 1, opacity: increasedContrast ? 0.32 : 0.102)
  }

  func controlFill(increasedContrast: Bool) -> Color {
    Color(.sRGB, red: 1, green: 1, blue: 1, opacity: increasedContrast ? 0.14 : 0.075)
  }

  func controlBorder(increasedContrast: Bool) -> Color {
    Color(.sRGB, red: 1, green: 1, blue: 1, opacity: increasedContrast ? 0.38 : 0.14)
  }

  func hairline(increasedContrast: Bool) -> Color {
    Color(.sRGB, red: 1, green: 1, blue: 1, opacity: increasedContrast ? 0.22 : 0.085)
  }

  static let q1 = LauncherPalette(
    baseRGB: LauncherRGB(hex: 0x120D0A),
    drawerTopRGB: LauncherRGB(hex: 0x241D18),
    drawerBottomRGB: LauncherRGB(hex: 0x130F0E),
    textPrimary: Color(rgba: 0xF8F3EBFF),
    textMuted: Color(rgba: 0xD5CAC0FF),
    accent: Color(rgba: 0xFF994FFF),
    buttonTop: Color(rgba: 0xDC702FFF),
    buttonMid: Color(rgba: 0xC3571BFF),
    buttonBottom: Color(rgba: 0xAA4012FF),
    buttonText: Color(rgba: 0xF8F3EBFF),
    buttonStroke: Color(rgba: 0xFFBB7990),
    buttonShadow: Color(rgba: 0xA541193D),
    toggleOn: Color(rgba: 0xB8561FFF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF),
    useExactQ1Overlays: true
  )

  static let q2 = LauncherPalette(
    baseRGB: LauncherRGB(hex: 0x0A100E),
    drawerTopRGB: LauncherRGB(hex: 0x111A17),
    drawerBottomRGB: LauncherRGB(hex: 0x0A100E),
    textPrimary: Color(rgba: 0xE9F1EEFF),
    textMuted: Color(rgba: 0xABBBB5FF),
    accent: Color(rgba: 0x80C8AEFF),
    buttonTop: Color(rgba: 0x6FB39AFF),
    buttonMid: Color(rgba: 0x4F9A82FF),
    buttonBottom: Color(rgba: 0x448E76FF),
    buttonText: Color(rgba: 0x04110DFF),
    buttonStroke: Color(rgba: 0xA4DEC890),
    buttonShadow: Color(rgba: 0x2E735E3D),
    toggleOn: Color(rgba: 0x3F7566FF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF),
    useExactQ1Overlays: false
  )

  static let q3 = LauncherPalette(
    baseRGB: LauncherRGB(hex: 0x131011),
    drawerTopRGB: LauncherRGB(hex: 0x211B1C),
    drawerBottomRGB: LauncherRGB(hex: 0x131011),
    textPrimary: Color(rgba: 0xF4EFEBFF),
    textMuted: Color(rgba: 0xBEB4B0FF),
    accent: Color(rgba: 0xF26D52FF),
    buttonTop: Color(rgba: 0xDA442AFF),
    buttonMid: Color(rgba: 0xB82E1BFF),
    buttonBottom: Color(rgba: 0x942414FF),
    buttonText: Color(rgba: 0xFFF8F5FF),
    buttonStroke: Color(rgba: 0xFF968090),
    buttonShadow: Color(rgba: 0x8C20123D),
    toggleOn: Color(rgba: 0x8F3224FF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF),
    useExactQ1Overlays: false
  )

  static let ql = LauncherPalette(
    baseRGB: LauncherRGB(hex: 0x121214),
    drawerTopRGB: LauncherRGB(hex: 0x1A1B1E),
    drawerBottomRGB: LauncherRGB(hex: 0x121214),
    textPrimary: Color(rgba: 0xF2F0ECFF),
    textMuted: Color(rgba: 0xB9B6B0FF),
    accent: Color(rgba: 0xFF6958FF),
    buttonTop: Color(rgba: 0xE23A2AFF),
    buttonMid: Color(rgba: 0xC4261AFF),
    buttonBottom: Color(rgba: 0x9E2016FF),
    buttonText: Color(rgba: 0xFFFFFFFF),
    buttonStroke: Color(rgba: 0xFF908290),
    buttonShadow: Color(rgba: 0x991E143D),
    toggleOn: Color(rgba: 0x9A3028FF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF),
    useExactQ1Overlays: false
  )

  static let q4 = LauncherPalette(
    baseRGB: LauncherRGB(hex: 0x0B100A),
    drawerTopRGB: LauncherRGB(hex: 0x131A11),
    drawerBottomRGB: LauncherRGB(hex: 0x0B100A),
    textPrimary: Color(rgba: 0xEEF3E6FF),
    textMuted: Color(rgba: 0xB4BFA8FF),
    accent: Color(rgba: 0xB8E13AFF),
    buttonTop: Color(rgba: 0xC9EE4AFF),
    buttonMid: Color(rgba: 0xA8D62BFF),
    buttonBottom: Color(rgba: 0x93BE2AFF),
    buttonText: Color(rgba: 0x0D1606FF),
    buttonStroke: Color(rgba: 0xE4FA9690),
    buttonShadow: Color(rgba: 0x6B91143D),
    toggleOn: Color(rgba: 0x6F9122FF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF),
    useExactQ1Overlays: false
  )
}

private struct LauncherPaletteKey: EnvironmentKey {
  static let defaultValue = LauncherPalette.q1
}

extension EnvironmentValues {
  var launcherPalette: LauncherPalette {
    get { self[LauncherPaletteKey.self] }
    set { self[LauncherPaletteKey.self] = newValue }
  }
}

struct LauncherArtwork: Equatable, Sendable {
  let backgroundResource: String
  let logoResource: String
  let backgroundRect: CGRect
  let logoBox: CGSize
  let logoCropRect: CGRect?

  var availableHorizontalOverscan: CGFloat {
    let leftOverscan = max(0, -backgroundRect.minX)
    let rightOverscan = max(0, backgroundRect.maxX - LauncherShellMetrics.referenceWidth)
    return min(leftOverscan, rightOverscan)
  }
}

struct LauncherSocialLink: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let title: String
  let url: URL
  let symbolName: String
  let actionLabel: String
}

struct LauncherCapabilities: Equatable, Hashable, Sendable {
  var supportsSteam: Bool = true
  var supportsFolder: Bool = true
  var supportsShareware: Bool = false
  var supportsMods: Bool = false
  var supportsSessionSupervision: Bool = false
  var supportsUpdates: Bool = true
  var supportsRollback: Bool = false
  var supportsPauseResume: Bool = false
  var supportsRepair: Bool = false
  var supportsReset: Bool = false
  var supportsRemove: Bool = false
}

struct LauncherProfile: Equatable, Sendable {
  let key: String
  let gameID: String?
  let displayName: String
  let releasePrefix: String
  let repository: String
  let footerDomain: String
  let footerAttribution: String
  let legalDisclaimerTitle: String
  let legalDisclaimerBody: String
  let artwork: LauncherArtwork
  let palette: LauncherPalette
  let discordLinks: [LauncherSocialLink]
  let websiteLinks: [LauncherSocialLink]
  let capabilities: LauncherCapabilities

  var releasesFallbackURL: URL {
    URL(string: "https://github.com/\(repository)/releases") ?? URL(string: "https://github.com")!
  }

  static let supportDiscordURL = URL(string: "https://discord.gg/AnV3fZWz2b")!

  static let q1 = LauncherProfile(
    key: "q1",
    gameID: "quake-metal",
    displayName: "Quake",
    releasePrefix: "quake1-v",
    repository: "jdrly/onmac-io",
    footerDomain: "quake.onmac.io",
    footerAttribution: "Quake on Mac by quake.onmac.io",
    legalDisclaimerTitle: "Independent fan project",
    legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake is a trademark of id Software LLC.",
    artwork: LauncherArtwork(
      backgroundResource: "q1-background.jpg",
      logoResource: "q1-logo.png",
      backgroundRect: CGRect(x: -341, y: 0, width: 1540, height: 700),
      logoBox: CGSize(width: 364, height: 42),
      logoCropRect: CGRect(x: 0, y: -7, width: 364, height: 204.75)
    ),
    palette: .q1,
    discordLinks: [
      LauncherSocialLink(
        id: "q1-discord-quakeworld",
        title: "Quake.World",
        url: URL(string: "https://discord.com/invite/quake-world-166866762787192833")!,
        symbolName: "bubble.left.and.bubble.right",
        actionLabel: "Join"
      ),
      LauncherSocialLink(
        id: "q1-discord-support",
        title: "quake.onmac.io support",
        url: supportDiscordURL,
        symbolName: "lifepreserver",
        actionLabel: "Join"
      ),
    ],
    websiteLinks: [
      LauncherSocialLink(
        id: "q1-web-hub",
        title: "QuakeWorld Hub",
        url: URL(string: "https://hub.quakeworld.nu/")!,
        symbolName: "dot.radiowaves.left.and.right",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "q1-web-slipseer",
        title: "Slipseer",
        url: URL(string: "https://www.slipseer.com/")!,
        symbolName: "map",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "q1-web-qwleague",
        title: "QWLeague",
        url: URL(string: "https://qwleague.com/")!,
        symbolName: "trophy",
        actionLabel: "Open"
      ),
    ],
    capabilities: LauncherCapabilities(
      supportsSteam: true,
      supportsFolder: true,
      supportsShareware: true,
      supportsMods: false,
      supportsSessionSupervision: false,
      supportsUpdates: true
    )
  )

  static let q2 = LauncherProfile(
    key: "q2",
    gameID: "quake2-native",
    displayName: "Quake II",
    releasePrefix: "quake2-v",
    repository: "jdrly/onmac-io",
    footerDomain: "quake.onmac.io",
    footerAttribution: "Quake on Mac by quake.onmac.io",
    legalDisclaimerTitle: "Independent fan project",
    legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake is a trademark of id Software LLC.",
    artwork: LauncherArtwork(
      backgroundResource: "q2-background.jpg",
      logoResource: "q2-logo.png",
      backgroundRect: CGRect(x: -354, y: 0, width: 1540, height: 700),
      logoBox: CGSize(width: 232, height: 76),
      logoCropRect: nil
    ),
    palette: .q2,
    discordLinks: [
      LauncherSocialLink(
        id: "q2-discord-dropslugs",
        title: "Drop Slugs",
        url: URL(string: "https://discord.gg/TYGQ2dxgMS")!,
        symbolName: "bubble.left.and.bubble.right",
        actionLabel: "Join"
      ),
      LauncherSocialLink(
        id: "q2-discord-support",
        title: "quake.onmac.io support",
        url: supportDiscordURL,
        symbolName: "lifepreserver",
        actionLabel: "Join"
      ),
    ],
    websiteLinks: [
      LauncherSocialLink(
        id: "q2-web-dropslugs",
        title: "Drop Slugs",
        url: URL(string: "https://www.dropslugs.com/")!,
        symbolName: "dot.radiowaves.left.and.right",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "q2-web-q2stats",
        title: "Q2Stats",
        url: URL(string: "https://q2stats.com/")!,
        symbolName: "chart.bar",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "q2-web-q2servers",
        title: "Q2Servers",
        url: URL(string: "https://q2servers.com/")!,
        symbolName: "server.rack",
        actionLabel: "Open"
      ),
    ],
    capabilities: LauncherCapabilities(
      supportsSteam: true,
      supportsFolder: true,
      supportsShareware: true,
      supportsMods: false,
      supportsSessionSupervision: false,
      supportsUpdates: true
    )
  )

  static let q3 = LauncherProfile(
    key: "q3",
    gameID: "quake3",
    displayName: "Quake III Arena",
    releasePrefix: "quake3-v",
    repository: "jdrly/onmac-io",
    footerDomain: "quake.onmac.io",
    footerAttribution: "Quake on Mac by quake.onmac.io",
    legalDisclaimerTitle: "Independent fan project",
    legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake is a trademark of id Software LLC.",
    artwork: LauncherArtwork(
      backgroundResource: "q3-background.jpg",
      logoResource: "q3-logo.png",
      backgroundRect: CGRect(x: -389, y: 0, width: 1540, height: 700),
      logoBox: CGSize(width: 218, height: 91),
      logoCropRect: nil
    ),
    palette: .q3,
    discordLinks: [
      LauncherSocialLink(
        id: "q3-discord-cpma",
        title: "CPMA",
        url: URL(string: "https://discord.com/servers/114018075937865732")!,
        symbolName: "bubble.left.and.bubble.right",
        actionLabel: "Join"
      ),
      LauncherSocialLink(
        id: "q3-discord-support",
        title: "quake.onmac.io support",
        url: supportDiscordURL,
        symbolName: "lifepreserver",
        actionLabel: "Join"
      ),
    ],
    websiteLinks: [
      LauncherSocialLink(
        id: "q3-web-pmp",
        title: "PlayMorePromode",
        url: URL(string: "https://www.playmorepromode.com/")!,
        symbolName: "flame",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "q3-web-lvlworld",
        title: "LvL World",
        url: URL(string: "https://lvlworld.com/")!,
        symbolName: "map",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "q3-web-quakehub",
        title: "QuakeHub",
        url: URL(string: "https://quakehub.net/quake-3-servers")!,
        symbolName: "server.rack",
        actionLabel: "Open"
      ),
    ],
    capabilities: LauncherCapabilities(
      supportsSteam: true,
      supportsFolder: true,
      supportsShareware: false,
      supportsMods: true,
      supportsSessionSupervision: false,
      supportsUpdates: true
    )
  )

  static let ql = LauncherProfile(
    key: "ql",
    gameID: "quakelive",
    displayName: "Quake Live",
    releasePrefix: "quakelive-v",
    repository: "jdrly/onmac-io",
    footerDomain: "quake.onmac.io",
    footerAttribution: "Quake on Mac by quake.onmac.io",
    legalDisclaimerTitle: "Independent fan project",
    legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake is a trademark of id Software LLC.",
    artwork: LauncherArtwork(
      backgroundResource: "ql-background.jpg",
      logoResource: "ql-logo.png",
      backgroundRect: CGRect(x: -435, y: 0, width: 1633, height: 700),
      logoBox: CGSize(width: 320, height: 81),
      logoCropRect: nil
    ),
    palette: .ql,
    discordLinks: [
      LauncherSocialLink(
        id: "ql-discord-quake",
        title: "QUAKE\u{00AE}",
        url: URL(string: "https://discord.com/invite/quake")!,
        symbolName: "bubble.left.and.bubble.right",
        actionLabel: "Join"
      ),
      LauncherSocialLink(
        id: "ql-discord-support",
        title: "quake.onmac.io support",
        url: supportDiscordURL,
        symbolName: "lifepreserver",
        actionLabel: "Join"
      ),
    ],
    websiteLinks: [
      LauncherSocialLink(
        id: "ql-web-plusforward",
        title: "Plus Forward",
        url: URL(string: "https://www.plusforward.net/")!,
        symbolName: "dot.radiowaves.left.and.right",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "ql-web-workshop",
        title: "Steam Workshop",
        url: URL(string: "https://steamcommunity.com/app/282440/workshop/")!,
        symbolName: "wrench.and.screwdriver",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "ql-web-quakehub",
        title: "QuakeHub",
        url: URL(string: "https://quakehub.net/quake-live-servers")!,
        symbolName: "server.rack",
        actionLabel: "Open"
      ),
    ],
    capabilities: LauncherCapabilities(
      supportsSteam: true,
      supportsFolder: true,
      supportsShareware: false,
      supportsMods: true,
      supportsSessionSupervision: false,
      supportsUpdates: true
    )
  )

  static let q4 = LauncherProfile(
    key: "q4",
    gameID: nil,
    displayName: "Quake 4",
    releasePrefix: "quake4-v",
    repository: "jdrly/onmac-io",
    footerDomain: "quake.onmac.io",
    footerAttribution: "Quake on Mac by quake.onmac.io",
    legalDisclaimerTitle: "Independent fan project",
    legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake is a trademark of id Software LLC.",
    artwork: LauncherArtwork(
      backgroundResource: "q4-background.jpg",
      logoResource: "q4-logo.png",
      backgroundRect: CGRect(x: -345, y: 0, width: 1540, height: 700),
      logoBox: CGSize(width: 244, height: 90),
      logoCropRect: nil
    ),
    palette: .q4,
    discordLinks: [
      LauncherSocialLink(
        id: "q4-discord-playq4",
        title: "PlayQ4",
        url: URL(string: "https://discord.com/invite/HYfMHJXSM7")!,
        symbolName: "bubble.left.and.bubble.right",
        actionLabel: "Join"
      ),
      LauncherSocialLink(
        id: "q4-discord-support",
        title: "quake.onmac.io support",
        url: supportDiscordURL,
        symbolName: "lifepreserver",
        actionLabel: "Join"
      ),
    ],
    websiteLinks: [
      LauncherSocialLink(
        id: "q4-web-playq4",
        title: "PlayQ4.net",
        url: URL(string: "https://playq4-net.webflow.io/")!,
        symbolName: "dot.radiowaves.left.and.right",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "q4-web-moddb",
        title: "Mod DB",
        url: URL(string: "https://www.moddb.com/games/quake-4/addons")!,
        symbolName: "shippingbox",
        actionLabel: "Open"
      ),
      LauncherSocialLink(
        id: "q4-web-quakehub",
        title: "QuakeHub",
        url: URL(string: "https://quakehub.net/quake-4-servers")!,
        symbolName: "server.rack",
        actionLabel: "Open"
      ),
    ],
    capabilities: LauncherCapabilities(
      supportsSteam: true,
      supportsFolder: true,
      supportsShareware: false,
      supportsMods: false,
      supportsSessionSupervision: false,
      supportsUpdates: false
    )
  )

  static let allProfiles: [LauncherProfile] = [.q1, .q2, .q3, .ql, .q4]
}
