// The design's components (the "Components" frame of the design file (not published)), one view or style
// each. Sizes, radii and spacing are the component's own numbers; colours are the theme's.
// Every control here is a real Button or Toggle under its look, so that the keyboard, the
// disabled state and VoiceOver work as they do for the system's controls.

import AppKit
import SwiftUI

// The pointer is over the view: for the hover look of a style, which has no state of its own
private struct Hovering<Content: View>: View {
  @State private var over = false
  @ViewBuilder let content: (Bool) -> Content

  var body: some View {
    content(over).onHover { over = $0 }
  }
}

// MARK: - Button / Primary

// The one main action of a window: the accent's gradient, the display face in capitals.
struct PrimaryButton: View {
  let title: String
  var icon: KitIcon? = nil
  var compact = false   // a long title in the pack's stage: the design sets it at 20 pt, 1 pt apart
  let action: () -> Void
  @Environment(\.theme) private var theme

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        if let icon { KitIconView(icon: icon) }
        // (a long title in a narrow place, the pack's stage, shrinks before it is cut)
        Text(title.uppercased()).kitDisplayCentred(compact ? 20 : 22, tracking: compact ? 1 : 1.5).lineLimit(1).minimumScaleFactor(0.7)
      }
      .padding(.horizontal, 10)
      .foregroundStyle(theme.onAccent)
    }
    .buttonStyle(PrimaryButtonStyle())
    .accessibilityLabel(title)
  }
}

struct PrimaryButtonStyle: ButtonStyle {
  @Environment(\.theme) private var theme
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return Hovering { over in
      configuration.label
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
        .background {
          shape.fill(LinearGradient(colors: [theme.accentHi, theme.accent], startPoint: .top, endPoint: .bottom))
            .shadow(color: Color(rgba: 0x00000059), radius: enabled ? 7 : 0, x: 0, y: enabled ? 4 : 0)
        }
        .brightness(configuration.isPressed ? -0.06 : over && enabled ? 0.04 : 0)
        .opacity(enabled ? 1 : 0.45)
        .contentShape(shape)
    }
  }
}

// MARK: - Button / Busy

// What stands in the main action's place while it is under way or done: a spinner or a dot, a
// line of text, and under it how far a start with several stages is. It is a status, not a
// button: nothing can be pressed while it shows.
struct BusyStatus: View {
  enum Mark {
    case spinner   // under way
    case dot       // there: the game runs. Still, so that nothing redraws beside the game
  }

  let label: String
  var mark: Mark = .spinner
  var stage: Int? = nil      // the stage a start is at, from 1; nil draws no stages
  var stages = 3
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        switch mark {
        case .spinner: Spinner()
        case .dot: StatusDot(color: theme.good, size: 8)
        }
        // one line where there is room (a launcher's window); in a narrow place (the pack's
        // stage) a long label shrinks a little, then takes a second line: it is never cut
        Text(label)
          .kitText(14, .semibold)
          .foregroundStyle(mark == .dot ? theme.fg : theme.fg2)
          .lineLimit(2)
          .minimumScaleFactor(0.85)
          .multilineTextAlignment(.center)
      }
      .padding(.top, stage == nil ? 0 : 5)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      if let stage {
        HStack(spacing: 4) {
          ForEach(1...stages, id: \.self) { n in
            RoundedRectangle(cornerRadius: 2)
              .fill(n < stage ? theme.fg2 : n == stage ? theme.accentText : theme.surfaceHi)
              .frame(height: 3)
          }
        }
      }
    }
    // (the room under the label is the stage marks': without them the label is in the middle.
    // The design's component keeps the 7 pt either way, which set a lone label 3.5 pt high.)
    .padding(EdgeInsets(top: 0, leading: 10, bottom: stage == nil ? 0 : 7, trailing: 10))
    .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.surface))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
  }
}

// Three quarters of a ring, turning. In a picture rendered without a window it stands still.
struct Spinner: View {
  var size: CGFloat = 16
  @Environment(\.theme) private var theme
  @Environment(\.kitChrome) private var chrome
  @State private var turning = false

  var body: some View {
    let width = size * 0.14   // the design's ring: inner radius 0.72 of the outer
    Circle()
      .inset(by: width / 2)
      .trim(from: 0, to: 0.75)
      .stroke(theme.accentText, style: StrokeStyle(lineWidth: width, lineCap: .butt))
      .rotationEffect(.degrees(turning ? 270 : -90))
      .frame(width: size, height: size)
      .onAppear {
        guard chrome == .window else { return }
        withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turning = true }
      }
      .accessibilityHidden(true)
  }
}

struct StatusDot: View {
  let color: Color
  var size: CGFloat = 7

  var body: some View {
    Circle().fill(color).frame(width: size, height: size).accessibilityHidden(true)
  }
}

// MARK: - Button / Secondary, Menu, Popup

// Every other action. `regular` is the one in a row or a footer, `small` the one inside a
// choice or a game's box, `large` a full-width one under a list, `tall` one that stands beside
// a primary button.
struct SecondaryButtonStyle: ButtonStyle {
  enum Size {
    case small, regular, large, tall

    var height: CGFloat {
      switch self {
      case .small: return 26
      case .regular: return 30
      case .large: return 44
      case .tall: return 52
      }
    }
    var padding: CGFloat {
      switch self {
      case .small: return 10
      case .regular, .large: return 12
      case .tall: return 20
      }
    }
    var text: CGFloat {
      switch self {
      case .small: return 12
      case .regular: return 13
      case .large, .tall: return 14
      }
    }
  }

  var size: Size = .regular
  var fullWidth = false
  var leading: CGFloat? = nil     // side paddings other than the size's (the menu and popup buttons)
  var trailing: CGFloat? = nil
  var radius: CGFloat = 7
  @Environment(\.theme) private var theme
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return Hovering { over in
      configuration.label
        .kitText(size.text, .medium)
        .foregroundStyle(theme.fg)
        .lineLimit(1)
        .padding(.leading, leading ?? size.padding)
        .padding(.trailing, trailing ?? size.padding)
        .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: size.height, maxHeight: size.height)
        .background(shape.fill(configuration.isPressed ? theme.surfaceHi : theme.surface))
        .overlay(shape.strokeBorder(over && enabled ? theme.fg3 : theme.border, lineWidth: 1))
        .opacity(enabled ? 1 : 0.45)
        .contentShape(shape)
    }
  }
}

extension View {
  func secondaryButton(_ size: SecondaryButtonStyle.Size = .regular, fullWidth: Bool = false) -> some View {
    buttonStyle(SecondaryButtonStyle(size: size, fullWidth: fullWidth))
  }
}

// One entry of a menu a button opens
struct KitMenuItem {
  var title = ""
  var enabled = true
  var checked = false
  var separator = false
  var action: () -> Void = {}

  static var divider: KitMenuItem { KitMenuItem(separator: true) }
}

// The view a menu opens under, and what the open menu's entries call
private final class MenuAnchor {
  weak var view: NSView?
  var targets: [MenuTarget] = []
}

private struct MenuAnchorView: NSViewRepresentable {
  let anchor: MenuAnchor

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    anchor.view = view
    return view
  }

  func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

private final class MenuTarget: NSObject {
  let action: () -> Void
  init(action: @escaping () -> Void) { self.action = action }
  @objc func run() { action() }
}

// A button that opens the system's own menu under itself. The button wears the kit's look; the
// menu is AppKit's, which already looks and behaves like the design's menu.
struct MenuButtonCore<Label: View>: View {
  let items: () -> [KitMenuItem]
  @ViewBuilder let label: () -> Label
  @State private var anchor = MenuAnchor()

  var body: some View {
    Button(action: open, label: label)
      .background(MenuAnchorView(anchor: anchor))
  }

  private func open() {
    let menu = NSMenu()
    menu.autoenablesItems = false
    var targets: [MenuTarget] = []
    for item in items() {
      if item.separator {
        menu.addItem(.separator())
        continue
      }
      let target = MenuTarget(action: item.action)
      targets.append(target)
      let entry = NSMenuItem(title: item.title, action: #selector(MenuTarget.run), keyEquivalent: "")
      entry.target = target
      entry.isEnabled = item.enabled
      entry.state = item.checked ? .on : .off
      menu.addItem(entry)
    }
    // a menu item holds its target weakly: they live on the anchor until the next menu opens,
    // also if AppKit sends the chosen entry's action after popUp has returned
    anchor.targets = targets
    if let view = anchor.view, view.window != nil {
      // under the button, its left edge on the button's
      let origin = view.isFlipped ? NSPoint(x: 0, y: view.bounds.height + 4) : NSPoint(x: 0, y: -4)
      _ = menu.popUp(positioning: nil, at: origin, in: view)
    } else {
      // the button's place is not known: the menu still opens, where the pointer is
      _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
  }
}

// Button / Menu: a name and a chevron, for the rare actions ("More")
struct MenuButton: View {
  let title: String
  let items: () -> [KitMenuItem]
  @Environment(\.theme) private var theme

  var body: some View {
    MenuButtonCore(items: items) {
      HStack(spacing: 6) {
        Text(title)
        KitIconView(icon: .chevronDown, size: 14).foregroundStyle(theme.fg2)
      }
    }
    .buttonStyle(SecondaryButtonStyle(leading: 12, trailing: 10))
  }
}

// Button / Popup: the current choice of a longer list, and the list as a menu
struct PopupButton: View {
  let options: [String]
  @Binding var selection: String
  var width: CGFloat? = nil
  @Environment(\.theme) private var theme

  var body: some View {
    MenuButtonCore(items: {
      options.map { option in
        KitMenuItem(title: option, checked: option == selection) { selection = option }
      }
    }) {
      HStack(spacing: 8) {
        Text(selection)
        if width != nil { Spacer(minLength: 0) }
        KitIconView(icon: .chevronsUpDown, size: 14).foregroundStyle(theme.fg2)
      }
      .frame(width: width.map { $0 - 20 })
    }
    .buttonStyle(SecondaryButtonStyle(leading: 12, trailing: 8))
  }
}

// The square button beside a game's Play in the pack: that game's own menu
struct IconMenuButton: View {
  let name: String
  let items: () -> [KitMenuItem]
  @Environment(\.theme) private var theme

  var body: some View {
    MenuButtonCore(items: items) {
      KitIconView(icon: .more).foregroundStyle(theme.fg2).frame(width: 44)
    }
    .buttonStyle(SecondaryButtonStyle(size: .tall, leading: 0, trailing: 0, radius: 10))
    .accessibilityLabel(name)
  }
}

// A link out of the app, in the accent's text colour
struct LinkButton: View {
  let title: String
  let action: () -> Void
  @Environment(\.theme) private var theme

  var body: some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Text(title).kitText(13, .medium)
        KitIconView(icon: .external, size: 13)
      }
      .foregroundStyle(theme.accentText)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Toggle

// Toggle / On, Off, Disabled. Use: Toggle(...).toggleStyle(KitToggleStyle()).labelsHidden()
struct KitToggleStyle: ToggleStyle {
  @Environment(\.theme) private var theme
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    Button { configuration.isOn.toggle() } label: {
      Capsule()
        .fill(configuration.isOn ? theme.accentQuiet : theme.surfaceHi)
        .frame(width: 38, height: 22)
        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
          Circle()
            .fill(configuration.isOn ? Color.white : Color(rgba: 0xD8D6D2FF))
            .frame(width: 18, height: 18)
            .shadow(color: Color(rgba: 0x00000055), radius: 1.5, x: 0, y: 1)
            .padding(2)
        }
        .opacity(enabled ? 1 : 0.45)
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .animation(.easeOut(duration: 0.12), value: configuration.isOn)
    .accessibilityRepresentation {
      Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
    }
  }
}

// MARK: - Segmented

// A choice between a few values, all visible. `segmentWidth` gives every option the same
// width (numbers); without it an option is as wide as its label.
struct Segmented<Value: Hashable>: View {
  struct Option {
    let label: String
    let value: Value
    var enabled = true
  }

  let name: String
  let options: [Option]
  @Binding var selection: Value
  var segmentWidth: CGFloat? = nil
  @Environment(\.theme) private var theme
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    HStack(spacing: 2) {
      ForEach(options, id: \.value) { option in
        let selected = option.value == selection
        Button { selection = option.value } label: {
          Text(option.label)
            .kitText(13, selected ? .semibold : .medium)
            .foregroundStyle(selected ? theme.fg : theme.fg2)
            .lineLimit(1)
            .padding(.horizontal, segmentWidth == nil ? 12 : 0)
            .frame(width: segmentWidth, height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? theme.surfaceHi : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!option.enabled)
        .opacity(option.enabled ? 1 : 0.4)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(2)
    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.surface))
    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
    .opacity(enabled ? 1 : 0.45)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(name)
  }
}

// MARK: - Progress

struct ProgressBar: View {
  let fraction: Double   // 0 to 1
  @Environment(\.theme) private var theme

  var body: some View {
    Capsule()
      .fill(theme.surfaceHi)
      .frame(height: 6)
      .overlay(alignment: .leading) {
        GeometryReader { box in
          Capsule().fill(theme.accentText).frame(width: box.size.width * min(max(fraction, 0), 1))
        }
      }
      .clipShape(Capsule())
      .accessibilityElement()
      .accessibilityValue("\(Int((min(max(fraction, 0), 1) * 100).rounded())) percent")
  }
}

// A measured amount: the bar and, under it, "62 of 126 MB"
struct ProgressAmount: View {
  let done: Int64
  let total: Int64
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ProgressBar(fraction: total > 0 ? Double(done) / Double(total) : 0)
      Text("\(megabytes(done)) of \(megabytes(total)) MB")
        .kitText(12)
        .foregroundStyle(theme.fg3)
        .monospacedDigit()
    }
  }
}

// Whole megabytes, grouped the English way ("1,740") like the rest of the window's text
func megabytes(_ bytes: Int64) -> String {
  (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_US")))
}

// MARK: - Markers

// Where a step of a list stands
enum StepState {
  case pending, current, done, failed
}

struct Marker: View {
  let state: StepState
  @Environment(\.theme) private var theme

  var body: some View {
    Group {
      switch state {
      case .pending:
        Circle().strokeBorder(theme.fg3, lineWidth: 1.5).frame(width: 15, height: 15)
      case .current:
        Spinner()
      case .done:
        KitIconView(icon: .done).foregroundStyle(theme.fg2).accessibilityHidden(false).accessibilityLabel("Done")
      case .failed:
        KitIconView(icon: .failed).foregroundStyle(theme.danger).accessibilityHidden(false).accessibilityLabel("Failed")
      }
    }
    .frame(width: 18, height: 18)
  }
}

// Radio / On, Off: the mark of one choice among a few rows
struct RadioMark: View {
  let on: Bool
  @Environment(\.theme) private var theme

  var body: some View {
    ZStack {
      Circle().strokeBorder(on ? theme.accentText : theme.fg3, lineWidth: 1.5).frame(width: 16, height: 16)
      if on { Circle().fill(theme.accentText).frame(width: 8, height: 8) }
    }
    .frame(width: 18, height: 18)
    .accessibilityHidden(true)
  }
}

// MARK: - Traffic lights

// The window's three buttons as the design draws them. macOS draws the real ones; these stand
// in a picture that is rendered without a window.
struct TrafficLights: View {
  var body: some View {
    HStack(spacing: 8) {
      Circle().fill(Color(rgba: 0xFF5F57FF)).frame(width: 12, height: 12)
      Circle().fill(Color(rgba: 0xFEBC2EFF)).frame(width: 12, height: 12)
      Circle().fill(Color(rgba: 0x28C840FF)).frame(width: 12, height: 12)
    }
    .accessibilityHidden(true)
  }
}
