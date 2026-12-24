import AppKit
import SwiftUI

struct Theme: Equatable {
  let id: String
  let bg: Color
  let bgRaised: Color
  let surface: Color
  let surfaceHi: Color
  let border: Color
  let fg: Color
  let fg2: Color
  let fg3: Color
  let accent: Color
  let accentHi: Color
  let onAccent: Color
  let accentText: Color
  let accentQuiet: Color
  let bgClear: Color
  let bgVeil: Color
  let menu: Color
  let good: Color
  let warning: Color
  let danger: Color
}

extension Color {
  init(rgba: UInt32) {
    self.init(.sRGB, red: Double((rgba >> 24) & 0xFF) / 255, green: Double((rgba >> 16) & 0xFF) / 255,
              blue: Double((rgba >> 8) & 0xFF) / 255, opacity: Double(rgba & 0xFF) / 255)
  }
}

private struct ThemeKey: EnvironmentKey {
  static let defaultValue = Theme.pack
}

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

enum Kit {
  @MainActor static var resources: URL = {
    let environment = ProcessInfo.processInfo.environment
    for key in ["ONMAC_KIT_RESOURCES", "QUAKE_KIT_RESOURCES"] {
      if let dir = environment[key], !dir.isEmpty {
        return URL(fileURLWithPath: dir)
      }
    }
    return Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
  }()

  static let displayFont = "BarlowCondensed-Bold"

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

  @MainActor static func art(_ name: String) -> NSImage? {
    if let image = artCache[name] { return image }
    let image = NSImage(contentsOf: resources.appendingPathComponent("Art").appendingPathComponent(name))
    artCache[name] = image
    return image
  }
  @MainActor private static var artCache: [String: NSImage] = [:]
}

enum KitWeight {
  case regular
  case medium
  case semibold
  case bold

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

  func kitDisplay(_ size: CGFloat = 22, tracking: CGFloat = 1.5) -> some View {
    font(.custom(Kit.displayFont, fixedSize: size)).tracking(tracking)
  }

  func kitDisplayCentred(_ size: CGFloat = 22, tracking: CGFloat = 1.5) -> some View {
    kitDisplay(size, tracking: tracking).offset(y: -Kit.displayCapsDrop(size))
  }
}

extension Kit {
  static func displayCapsDrop(_ size: CGFloat) -> CGFloat {
    guard let font = NSFont(name: displayFont, size: size) else { return 0 }
    return ((font.ascender + font.descender - font.capHeight) / 2 * 2).rounded() / 2
  }
}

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
