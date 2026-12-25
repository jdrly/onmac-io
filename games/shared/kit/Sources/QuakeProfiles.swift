import Foundation
import SwiftUI

extension LauncherPalette {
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
    horizontalOverlay: [
      .init(color: Color(rgba: 0x0E0A09F5), location: 0.00),
      .init(color: Color(rgba: 0x100D0AED), location: 0.26),
      .init(color: Color(rgba: 0x100D0ACF), location: 0.39),
      .init(color: Color(rgba: 0x100D0A31), location: 0.56),
      .init(color: Color(rgba: 0x100D0A00), location: 0.77),
    ],
    verticalOverlay: [
      .init(color: Color(rgba: 0x100B0948), location: 0.00),
      .init(color: Color(rgba: 0x100B0900), location: 0.20),
      .init(color: Color(rgba: 0x0F0B0800), location: 0.72),
      .init(color: Color(rgba: 0x100A09DE), location: 1.00),
    ]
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
    danger: Color(rgba: 0xFF6B5EFF)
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
    danger: Color(rgba: 0xFF6B5EFF)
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
    danger: Color(rgba: 0xFF6B5EFF)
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
    danger: Color(rgba: 0xFF6B5EFF)
  )
}

extension LauncherProfile {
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
    ]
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
    legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake II is a trademark of id Software LLC.",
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
    ]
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
    legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake III Arena is a trademark of id Software LLC.",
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
    ]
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
    legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake Live is a trademark of id Software LLC.",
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
    ]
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
    legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake 4 is a trademark of id Software LLC.",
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
    ]
  )

  static let allProfiles: [LauncherProfile] = [.q1, .q2, .q3, .ql, .q4]
}

struct LauncherWatchTiming: Equatable, Sendable {
  var stability: TimeInterval = 1.0
  var poll: TimeInterval = 0.5

  var settle: TimeInterval { stability + 2 * poll }

  static let current = resolve(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment)

  static func resolve(arguments: [String], environment: [String: String]) -> Self {
    var timing = Self()
    guard arguments.contains("--drive") else { return timing }
    func seconds(_ key: String) -> TimeInterval? {
      environment[key].flatMap(TimeInterval.init).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }
    timing.stability = seconds("FIRSTSTART_STABILITY_SECS") ?? timing.stability
    timing.poll = seconds("FIRSTSTART_POLL_SECS") ?? timing.poll
    return timing
  }
}

struct LauncherPackStability {
  private var lastStamp: [(Int64, TimeInterval)] = []
  private var lastPacks: [LauncherPackState] = []
  private var unchangedSince: Date?

  mutating func update(
    stamps: [(Int64, TimeInterval)], packs: [LauncherPackState], hasTempFiles: Bool,
    now: Date, interval: TimeInterval
  ) -> Bool {
    guard !hasTempFiles, !packs.contains(.absent), !packs.contains(.incomplete) else {
      unchangedSince = nil
      return false
    }
    guard let unchangedSince, packs == lastPacks, stamps.elementsEqual(lastStamp, by: ==) else {
      lastStamp = stamps
      lastPacks = packs
      self.unchangedSince = now
      return false
    }
    return now.timeIntervalSince(unchangedSince) >= interval
  }
}

enum LauncherPackState: Sendable {
  case absent, incomplete, invalid, verified

  static func rows(_ packs: [Self], prefix: String, hasTempFiles: Bool, stable: Bool) -> [LauncherFileCheckRow] {
    packs.enumerated().map { index, pack in
      let id = "pak\(index)"
      let filename = "\(prefix)\(id).pak"
      switch pack {
      case .absent where !hasTempFiles && (index == 0 || packs[index - 1] != .verified):
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Waiting", state: .pending)
      case .verified where !hasTempFiles:
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Verified", state: .done)
      case .invalid where stable && !hasTempFiles:
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Invalid", state: .failed)
      default:
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Downloading", state: .current)
      }
    }
  }
}
