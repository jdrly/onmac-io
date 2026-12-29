import Foundation
#if canImport(SwiftUI)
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

  private static func quake(
    key: String,
    gameID: String,
    displayName: String,
    releasePrefix: String,
    backgroundRect: CGRect,
    logoBox: CGSize,
    logoCropRect: CGRect? = nil,
    palette: LauncherPalette,
    discord: (id: String, title: String, url: String),
    websites: [(id: String, title: String, url: String, symbolName: String)]
  ) -> LauncherProfile {
    LauncherProfile(
      key: key,
      gameID: gameID,
      displayName: displayName,
      releasePrefix: releasePrefix,
      repository: "jdrly/onmac-io",
      footerDomain: "quake.onmac.io",
      footerAttribution: "Quake on Mac by quake.onmac.io",
      legalDisclaimerTitle: "Independent fan project",
      legalDisclaimerBody: "Unofficial. Not made, endorsed or supported by id Software or Bethesda. \(displayName) is a trademark of id Software LLC.",
      artwork: LauncherArtwork(
        backgroundResource: "\(key)-background.jpg",
        logoResource: "\(key)-logo.png",
        backgroundRect: backgroundRect,
        logoBox: logoBox,
        logoCropRect: logoCropRect
      ),
      palette: palette,
      discordLinks: [
        LauncherSocialLink(
          id: "\(key)-discord-\(discord.id)",
          title: discord.title,
          url: URL(string: discord.url)!,
          symbolName: "bubble.left.and.bubble.right",
          actionLabel: "Join"
        ),
        LauncherSocialLink(
          id: "\(key)-discord-support",
          title: "quake.onmac.io support",
          url: supportDiscordURL,
          symbolName: "lifepreserver",
          actionLabel: "Join"
        ),
      ],
      websiteLinks: websites.map {
        LauncherSocialLink(
          id: "\(key)-web-\($0.id)",
          title: $0.title,
          url: URL(string: $0.url)!,
          symbolName: $0.symbolName,
          actionLabel: "Open"
        )
      }
    )
  }

  static let q1 = quake(
    key: "q1",
    gameID: "quake-metal",
    displayName: "Quake",
    releasePrefix: "quake1-v",
    backgroundRect: CGRect(x: -341, y: 0, width: 1540, height: 700),
    logoBox: CGSize(width: 364, height: 42),
    logoCropRect: CGRect(x: 0, y: -7, width: 364, height: 204.75),
    palette: .q1,
    discord: ("quakeworld", "Quake.World", "https://discord.com/invite/quake-world-166866762787192833"),
    websites: [
      ("hub", "QuakeWorld Hub", "https://hub.quakeworld.nu/", "dot.radiowaves.left.and.right"),
      ("slipseer", "Slipseer", "https://www.slipseer.com/", "map"),
      ("qwleague", "QWLeague", "https://qwleague.com/", "trophy"),
    ]
  )

  static let q2 = quake(
    key: "q2",
    gameID: "quake2-native",
    displayName: "Quake II",
    releasePrefix: "quake2-v",
    backgroundRect: CGRect(x: -354, y: 0, width: 1540, height: 700),
    logoBox: CGSize(width: 232, height: 76),
    palette: .q2,
    discord: ("dropslugs", "Drop Slugs", "https://discord.gg/TYGQ2dxgMS"),
    websites: [
      ("dropslugs", "Drop Slugs", "https://www.dropslugs.com/", "dot.radiowaves.left.and.right"),
      ("q2stats", "Q2Stats", "https://q2stats.com/", "chart.bar"),
      ("q2servers", "Q2Servers", "https://q2servers.com/", "server.rack"),
    ]
  )

  static let q3 = quake(
    key: "q3",
    gameID: "quake3",
    displayName: "Quake III Arena",
    releasePrefix: "quake3-v",
    backgroundRect: CGRect(x: -389, y: 0, width: 1540, height: 700),
    logoBox: CGSize(width: 218, height: 91),
    palette: .q3,
    discord: ("cpma", "CPMA", "https://discord.com/servers/114018075937865732"),
    websites: [
      ("pmp", "PlayMorePromode", "https://www.playmorepromode.com/", "flame"),
      ("lvlworld", "LvL World", "https://lvlworld.com/", "map"),
      ("quakehub", "QuakeHub", "https://quakehub.net/quake-3-servers", "server.rack"),
    ]
  )

  static let ql = quake(
    key: "ql",
    gameID: "quakelive",
    displayName: "Quake Live",
    releasePrefix: "quakelive-v",
    backgroundRect: CGRect(x: -435, y: 0, width: 1633, height: 700),
    logoBox: CGSize(width: 320, height: 81),
    palette: .ql,
    discord: ("quake", "QUAKE\u{00AE}", "https://discord.com/invite/quake"),
    websites: [
      ("plusforward", "Plus Forward", "https://www.plusforward.net/", "dot.radiowaves.left.and.right"),
      ("workshop", "Steam Workshop", "https://steamcommunity.com/app/282440/workshop/", "wrench.and.screwdriver"),
      ("quakehub", "QuakeHub", "https://quakehub.net/quake-live-servers", "server.rack"),
    ]
  )

  static let q4 = quake(
    key: "q4",
    gameID: "quake4",
    displayName: "Quake 4",
    releasePrefix: "quake4-v",
    backgroundRect: CGRect(x: -345, y: 0, width: 1540, height: 700),
    logoBox: CGSize(width: 244, height: 90),
    palette: .q4,
    discord: ("playq4", "PlayQ4", "https://discord.com/invite/HYfMHJXSM7"),
    websites: [
      ("playq4", "PlayQ4.net", "https://playq4-net.webflow.io/", "dot.radiowaves.left.and.right"),
      ("moddb", "Mod DB", "https://www.moddb.com/games/quake-4/addons", "shippingbox"),
      ("quakehub", "QuakeHub", "https://quakehub.net/quake-4-servers", "server.rack"),
    ]
  )

  static let allProfiles: [LauncherProfile] = [.q1, .q2, .q3, .ql, .q4]
}
#endif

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

#if canImport(SwiftUI)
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
      case .absent where !hasTempFiles || packs[..<index].contains(where: { $0 != .verified }):
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Waiting", state: .pending)
      case .verified:
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Verified", state: .done)
      case .invalid where stable && !hasTempFiles:
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Invalid", state: .failed)
      default:
        return LauncherFileCheckRow(id: id, filename: filename, statusText: "Downloading", state: .current)
      }
    }
  }
}
#endif
