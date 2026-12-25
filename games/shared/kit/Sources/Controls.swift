import AppKit
import SwiftUI

private struct Hovering<Content: View>: View {
  @State private var over = false
  @ViewBuilder let content: (Bool) -> Content

  var body: some View {
    content(over).onHover { over = $0 }
  }
}

struct PrimaryButton: View {
  let title: String
  var icon: KitIcon? = nil
  var compact = false
  let action: () -> Void
  @Environment(\.theme) private var theme

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        if let icon { KitIconView(icon: icon) }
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

struct BusyStatus: View {
  enum Mark {
    case spinner
    case dot
  }

  let label: String
  var mark: Mark = .spinner
  var stage: Int? = nil
  var stages = 3
  @Environment(\.theme) private var theme

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        switch mark {
        case .spinner: Spinner()
        case .dot: StatusDot(color: theme.good, size: 8)
        }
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
    .padding(EdgeInsets(top: 0, leading: 10, bottom: stage == nil ? 0 : 7, trailing: 10))
    .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52)
    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.surface))
    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.border, lineWidth: 1))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(label)
  }
}

struct Spinner: View {
  var size: CGFloat = 16
  @Environment(\.theme) private var theme
  @Environment(\.kitChrome) private var chrome
  @State private var turning = false

  var body: some View {
    let width = size * 0.14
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
  var leading: CGFloat? = nil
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

struct KitMenuItem {
  var title = ""
  var enabled = true
  var checked = false
  var separator = false
  var action: () -> Void = {}

  static var divider: KitMenuItem { KitMenuItem(separator: true) }
}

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
    anchor.targets = targets
    if let view = anchor.view, view.window != nil {
      let origin = view.isFlipped ? NSPoint(x: 0, y: view.bounds.height + 4) : NSPoint(x: 0, y: -4)
      _ = menu.popUp(positioning: nil, at: origin, in: view)
    } else {
      _ = menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
  }
}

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
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.controlRadius, style: .continuous)
    let segment = RoundedRectangle(cornerRadius: LauncherShellMetrics.controlInnerRadius, style: .continuous)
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
            .background(segment.fill(selected ? theme.surfaceHi : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!option.enabled)
        .opacity(option.enabled ? 1 : 0.4)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(2)
    .background(shape.fill(theme.surface))
    .overlay(shape.strokeBorder(theme.border, lineWidth: 1))
    .opacity(enabled ? 1 : 0.45)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(name)
  }
}

struct ProgressBar: View {
  let fraction: Double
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

func megabytes(_ bytes: Int64) -> String {
  (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(0)).locale(Locale(identifier: "en_US")))
}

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

struct TrafficLights: View {
  static let inset: CGFloat = 9
  static let diameter: CGFloat = 14
  static let gap: CGFloat = 9

  var body: some View {
    HStack(spacing: Self.gap) {
      Circle().fill(Color(rgba: 0xFF5F57FF)).frame(width: Self.diameter, height: Self.diameter)
      Circle().fill(Color(rgba: 0xFEBC2EFF)).frame(width: Self.diameter, height: Self.diameter)
      Circle().fill(Color(rgba: 0x28C840FF)).frame(width: Self.diameter, height: Self.diameter)
    }
    .accessibilityHidden(true)
  }
}
