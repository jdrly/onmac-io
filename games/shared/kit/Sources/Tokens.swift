import SwiftUI

extension Theme {
  static let ql = Theme(
    id: "ql",
    bg: Color(rgba: 0x121214FF),
    bgRaised: Color(rgba: 0x1A1B1EFF),
    surface: Color(rgba: 0x26272CFF),
    surfaceHi: Color(rgba: 0x3A3C43FF),
    border: Color(rgba: 0x34363CFF),
    fg: Color(rgba: 0xF2F0ECFF),
    fg2: Color(rgba: 0xB9B6B0FF),
    fg3: Color(rgba: 0x8A8782FF),
    accent: Color(rgba: 0xC4261AFF),
    accentHi: Color(rgba: 0xE23A2AFF),
    onAccent: Color(rgba: 0xFFFFFFFF),
    accentText: Color(rgba: 0xF0624FFF),
    accentQuiet: Color(rgba: 0x9A3028FF),
    bgClear: Color(rgba: 0x12121400),
    bgVeil: Color(rgba: 0x121214B3),
    menu: Color(rgba: 0x2A2B30FF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF)
  )
  static let q4 = Theme(
    id: "q4",
    bg: Color(rgba: 0x0B100AFF),
    bgRaised: Color(rgba: 0x131A11FF),
    surface: Color(rgba: 0x1D271AFF),
    surfaceHi: Color(rgba: 0x2E3D29FF),
    border: Color(rgba: 0x2C3A27FF),
    fg: Color(rgba: 0xEEF3E6FF),
    fg2: Color(rgba: 0xB4BFA8FF),
    fg3: Color(rgba: 0x84907AFF),
    accent: Color(rgba: 0xA8D62BFF),
    accentHi: Color(rgba: 0xC9EE4AFF),
    onAccent: Color(rgba: 0x0D1606FF),
    accentText: Color(rgba: 0xB7E23AFF),
    accentQuiet: Color(rgba: 0x6F9122FF),
    bgClear: Color(rgba: 0x0B100A00),
    bgVeil: Color(rgba: 0x0B100AB3),
    menu: Color(rgba: 0x222D1FFF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF)
  )
  static let q1 = Theme(
    id: "q1",
    bg: Color(rgba: 0x120D0AFF),
    bgRaised: Color(rgba: 0x1B1410FF),
    surface: Color(rgba: 0x281D17FF),
    surfaceHi: Color(rgba: 0x3D2D23FF),
    border: Color(rgba: 0x3B2B21FF),
    fg: Color(rgba: 0xF3ECE4FF),
    fg2: Color(rgba: 0xC2B4A6FF),
    fg3: Color(rgba: 0x948677FF),
    accent: Color(rgba: 0xB8561FFF),
    accentHi: Color(rgba: 0xD9722EFF),
    onAccent: Color(rgba: 0xFFF6ECFF),
    accentText: Color(rgba: 0xE08B4AFF),
    accentQuiet: Color(rgba: 0x8C4A22FF),
    bgClear: Color(rgba: 0x120D0A00),
    bgVeil: Color(rgba: 0x120D0AB3),
    menu: Color(rgba: 0x2E221BFF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF)
  )
  static let q2 = Theme(
    id: "q2",
    bg: Color(rgba: 0x0A100EFF),
    bgRaised: Color(rgba: 0x111A17FF),
    surface: Color(rgba: 0x1A2622FF),
    surfaceHi: Color(rgba: 0x2A3C36FF),
    border: Color(rgba: 0x293A34FF),
    fg: Color(rgba: 0xE9F1EEFF),
    fg2: Color(rgba: 0xABBBB5FF),
    fg3: Color(rgba: 0x7C8C84FF),
    accent: Color(rgba: 0x4F9A82FF),
    accentHi: Color(rgba: 0x6FB39AFF),
    onAccent: Color(rgba: 0x04110DFF),
    accentText: Color(rgba: 0x7CC4AAFF),
    accentQuiet: Color(rgba: 0x3F7566FF),
    bgClear: Color(rgba: 0x0A100E00),
    bgVeil: Color(rgba: 0x0A100EB3),
    menu: Color(rgba: 0x1F2C28FF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF)
  )
  static let pack = Theme(
    id: "pack",
    bg: Color(rgba: 0x101113FF),
    bgRaised: Color(rgba: 0x18191CFF),
    surface: Color(rgba: 0x232529FF),
    surfaceHi: Color(rgba: 0x373A40FF),
    border: Color(rgba: 0x33353AFF),
    fg: Color(rgba: 0xF1EFEAFF),
    fg2: Color(rgba: 0xB6B4AEFF),
    fg3: Color(rgba: 0x898781FF),
    accent: Color(rgba: 0xEFE8DCFF),
    accentHi: Color(rgba: 0xFFFFFFFF),
    onAccent: Color(rgba: 0x141414FF),
    accentText: Color(rgba: 0xEFE8DCFF),
    accentQuiet: Color(rgba: 0x3E9B4FFF),
    bgClear: Color(rgba: 0x10111300),
    bgVeil: Color(rgba: 0x101113B3),
    menu: Color(rgba: 0x28292EFF),
    good: Color(rgba: 0x6CC468FF),
    warning: Color(rgba: 0xF0A040FF),
    danger: Color(rgba: 0xFF6B5EFF)
  )
  static let all: [Theme] = [.ql, .q4, .q1, .q2, .pack]
}

enum Tokens {
  static let radiusWindow: CGFloat = 14
  static let radiusPanel: CGFloat = 10
  static let radiusButton: CGFloat = 8
  static let fontBody = "Inter"
  static let fontDisplay = "Barlow Condensed"
}
