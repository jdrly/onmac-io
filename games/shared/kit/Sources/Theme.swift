// The launcher kit: what every launcher window is built from (Quake Live's, Quake 4's, the first
// start of Quake and Quake II, and the pack). The design is a file that is not published: its
// variables are Tokens.swift (generated), its components are Controls.swift and Rows.swift.
//
// A theme is one game's colours. A view reads it from the environment, so a game's panel inside
// the pack's window keeps its own colours: `.theme(.ql)` on the panel is all it takes.

import AppKit
import SwiftUI

struct Theme: Equatable {
  let id: String
  let bg: Color           // the window
  let bgRaised: Color     // a panel on it
  let surface: Color      // a control on a panel
  let surfaceHi: Color    // the selected part of a control, an empty track
  let border: Color
  let fg: Color
  let fg2: Color          // secondary text, quiet icons
  let fg3: Color          // hints, values, disabled labels
  let accent: Color       // the main action's fill, with accentHi above it
  let accentHi: Color
  let onAccent: Color
  let accentText: Color   // the accent where it is text or a thin mark: progress, spinner, links
  let accentQuiet: Color  // a switch that is on
  let bgClear: Color      // bg at no opacity and at 70%, for the scrim over a header's picture
  let bgVeil: Color
  let menu: Color
  let good: Color
  let warning: Color
  let danger: Color
}

extension Color {
  // 0xRRGGBBAA, sRGB
  init(rgba: UInt32) {
    self.init(.sRGB, red: Double((rgba >> 24) & 0xFF) / 255, green: Double((rgba >> 16) & 0xFF) / 255,
              blue: Double((rgba >> 8) & 0xFF) / 255, opacity: Double(rgba & 0xFF) / 255)
  }
}

private struct ThemeKey: EnvironmentKey {
  static let defaultValue = Theme.pack
}

// How the window's own controls are drawn: by macOS in a real window, as the design's three
// dots in a picture rendered without one.
enum KitChrome {
  case window, picture
}

private struct ChromeKey: EnvironmentKey {
  static let defaultValue = KitChrome.window
}

extension EnvironmentValues {
  var theme: Theme {
    get { self[ThemeKey.self] }
    set { self[ThemeKey.self] = newValue }
  }
  var kitChrome: KitChrome {
    get { self[ChromeKey.self] }
    set { self[ChromeKey.self] = newValue }
  }
}

extension View {
  func theme(_ theme: Theme) -> some View { environment(\.theme, theme) }
}

// MARK: - Resources

// Fonts/ and Art/ of the app that uses the kit: its bundle's Resources, or QUAKE_KIT_RESOURCES.
enum Kit {
  @MainActor static var resources: URL = {
    if let dir = ProcessInfo.processInfo.environment["QUAKE_KIT_RESOURCES"], !dir.isEmpty {
      return URL(fileURLWithPath: dir)
    }
    return Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
  }()

  // The display face (the design's font-display, Barlow Condensed Bold), by its PostScript name
  static let displayFont = "BarlowCondensed-Bold"

  // Registers the bundled typefaces for this process only. Once, before the first window.
  // False when the display face is still missing afterwards: text set in it would fall back to
  // the system font without a word.
  @MainActor @discardableResult
  static func registerFonts() -> Bool {
    if !fontsRegistered {
      fontsRegistered = true
      let dir = resources.appendingPathComponent("Fonts")
      let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
      for url in urls where url.pathExtension == "ttf" {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
      }
    }
    return NSFont(name: displayFont, size: 22) != nil
  }
  @MainActor private static var fontsRegistered = false

  // A picture from Art/, decoded once
  @MainActor static func art(_ name: String) -> NSImage? {
    if let image = artCache[name] { return image }
    let image = NSImage(contentsOf: resources.appendingPathComponent("Art").appendingPathComponent(name))
    artCache[name] = image
    return image
  }
  @MainActor private static var artCache: [String: NSImage] = [:]
}

// MARK: - Text

// The design sets its body text in Inter as a stand-in for the system font. A line of text is
// as high as the design's line (Inter's own, 1.21 em, where the design names none), so that
// rows come out at the design's heights whatever the system font's own line is.
//
// A weight is the design's name for it, drawn one step lighter: at the same weight the system
// font is visibly heavier on these dark surfaces than the design's Inter, and what was signed
// off is how the design looks (decided 2026-11-24, with both side by side).
enum KitWeight {
  case regular    // the design's 400
  case medium     // 500
  case semibold   // 600
  case bold       // 700

  var font: Font.Weight {
    switch self {
    case .regular: return .regular
    case .medium: return .regular
    case .semibold: return .medium
    case .bold: return .semibold
    }
  }
}

extension View {
  // Body text. `line` is the design's line height; left out, it is Inter's own (1.21 em).
  @ViewBuilder func kitText(_ size: CGFloat, _ weight: KitWeight = .regular, line: CGFloat? = nil) -> some View {
    let text = font(.system(size: size, weight: weight.font))
    let height = line ?? (size * 1.21).rounded()
    if #available(macOS 26.0, *) {
      text.lineHeight(.exact(points: height))
    } else {
      let font = NSFont.systemFont(ofSize: size)
      text.lineSpacing(max(0, height - (font.ascender - font.descender + font.leading)))
    }
  }

  // The display face: button labels and a window's name, in capitals with the design's spacing
  func kitDisplay(_ size: CGFloat = 22, tracking: CGFloat = 1.5) -> some View {
    font(.custom(Kit.displayFont, fixedSize: size)).tracking(tracking)
  }

  // The same, for a title that stands alone in a box (a button): its capitals in the middle of
  // the box, not its line. Layout centres the line, and the capitals do not sit in the middle
  // of it (Kit.displayCapsDrop).
  func kitDisplayCentred(_ size: CGFloat = 22, tracking: CGFloat = 1.5) -> some View {
    kitDisplay(size, tracking: tracking).offset(y: -Kit.displayCapsDrop(size))
  }
}

extension Kit {
  // How far the middle of the display face's capitals lies under the middle of their line. A
  // line is as high as the face's ascent and descent together, and the capitals stand on the
  // baseline and end under the ascent: Barlow Condensed has 1000, 200 and 700 units of 1000, so
  // 50, which is 1.1 pt at 22 pt. To whole pixels of a Retina display, so the letters stay sharp.
  static func displayCapsDrop(_ size: CGFloat) -> CGFloat {
    guard let font = NSFont(name: displayFont, size: size) else { return 0 }
    return ((font.ascender + font.descender - font.capHeight) / 2 * 2).rounded() / 2
  }
}

// MARK: - Icons

// One icon per meaning. The design draws them with Lucide; the apps use the system's symbols
// of the same meaning, the way the design's Inter stands for the system font.
enum KitIcon: String {
  case play = "play"
  case download = "arrow.down.to.line"
  case retry = "arrow.clockwise"
  case window = "macwindow"
  case chevronDown = "chevron.down"
  case chevronRight = "chevron.right"
  case chevronsUpDown = "chevron.up.chevron.down"
  case done = "checkmark.circle"
  case failed = "exclamationmark.triangle"
  case more = "ellipsis"
  case external = "arrow.up.right"
  case folder = "folder"
}

struct KitIconView: View {
  let icon: KitIcon
  var size: CGFloat = 18

  var body: some View {
    Image(systemName: icon.rawValue)
      .font(.system(size: size * 0.9, weight: .medium))
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}
