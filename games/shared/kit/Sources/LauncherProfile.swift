import Foundation
#if canImport(SwiftUI)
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
  static let patchNotesCopyHeight: CGFloat = 92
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

  static let drawerY: CGFloat = 12
  static let drawerWidth: CGFloat = 512
  static let drawerHeight: CGFloat = 676
  static let windowRadius: CGFloat = 24
  static let drawerRadius = windowRadius - drawerY
  static let drawerMargin: CGFloat = 22
  static let drawerHeaderY: CGFloat = 15
  static let drawerHeaderHeight: CGFloat = 38
  static let drawerCloseSize: CGFloat = 30
  static let drawerFooterDividerY: CGFloat = 631
  static let drawerTabsX: CGFloat = 10
  static let drawerTabsHeight: CGFloat = 64
  static let drawerSectionGap: CGFloat = 20
  static let drawerSectionHeaderGap: CGFloat = 9

  static let cardRadius: CGFloat = 10
  static let controlRadius = Tokens.radiusButton
  static let controlInnerRadius: CGFloat = 6
  static let segmentInset: CGFloat = 3
  static let segmentRadius = cardRadius - segmentInset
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
  var horizontalOverlay: [Gradient.Stop]?
  var verticalOverlay: [Gradient.Stop]?

  var base: Color { baseRGB.color() }

  func drawerTop(reduceTransparency: Bool) -> Color {
    drawerTopRGB.color(alphaByte: reduceTransparency ? 0xFC : 0xED)
  }

  func drawerBottom(reduceTransparency: Bool) -> Color {
    drawerBottomRGB.color(alphaByte: reduceTransparency ? 0xFA : 0xE8)
  }

  var horizontalOverlayStops: [Gradient.Stop] {
    horizontalOverlay ?? [
      .init(color: baseRGB.color(alphaByte: 0xF5), location: 0.00),
      .init(color: baseRGB.color(alphaByte: 0xED), location: 0.26),
      .init(color: baseRGB.color(alphaByte: 0xCF), location: 0.39),
      .init(color: baseRGB.color(alphaByte: 0x31), location: 0.56),
      .init(color: baseRGB.color(alphaByte: 0x00), location: 0.77),
    ]
  }

  var verticalOverlayStops: [Gradient.Stop] {
    verticalOverlay ?? [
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
}

private struct LauncherPaletteKey: EnvironmentKey {
  static let defaultValue = LauncherPalette(
    baseRGB: LauncherRGB(hex: 0x101113),
    drawerTopRGB: LauncherRGB(hex: 0x18191C),
    drawerBottomRGB: LauncherRGB(hex: 0x101113),
    textPrimary: Theme.pack.fg,
    textMuted: Theme.pack.fg2,
    accent: Theme.pack.accent,
    buttonTop: Theme.pack.accentHi,
    buttonMid: Theme.pack.accent,
    buttonBottom: Theme.pack.fg2,
    buttonText: Theme.pack.onAccent,
    buttonStroke: Theme.pack.border,
    buttonShadow: .black.opacity(0.25),
    toggleOn: Theme.pack.accentQuiet,
    good: Theme.pack.good,
    warning: Theme.pack.warning,
    danger: Theme.pack.danger
  )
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
}

struct LauncherSocialLink: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let title: String
  let url: URL
  let symbolName: String
  let actionLabel: String
}
#endif

struct LauncherProfile: Equatable, Sendable {
  let key: String
  let gameID: String?
  let displayName: String
  let releasePrefix: String
  let repository: String
  #if canImport(SwiftUI)
  let footerDomain: String
  let footerAttribution: String
  let legalDisclaimerTitle: String
  let legalDisclaimerBody: String
  let artwork: LauncherArtwork
  let palette: LauncherPalette
  let discordLinks: [LauncherSocialLink]
  let websiteLinks: [LauncherSocialLink]
  #endif

  var releasesFallbackURL: URL {
    URL(string: "https://github.com/\(repository)/releases") ?? URL(string: "https://github.com")!
  }
}
