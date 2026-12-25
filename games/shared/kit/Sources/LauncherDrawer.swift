import AppKit
import SwiftUI

struct LauncherButtonMeasurement: Equatable, Hashable, Sendable {
  let label: String
  let extraContentWidth: CGFloat

  init(label: String, extraContentWidth: CGFloat = 0) {
    self.label = label
    self.extraContentWidth = extraContentWidth
  }
}

@MainActor
enum LauncherButtonWidthMeasurer {
  static func uniformWidth(
    for items: [LauncherButtonMeasurement],
    minimum: CGFloat = 92
  ) -> CGFloat {
    let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    let attributes: [NSAttributedString.Key: Any] = [.font: font]
    let horizontalInset = LauncherShellMetrics.settingsButtonHorizontalInset * 2
    var widest: CGFloat = minimum
    for item in items where !item.label.isEmpty {
      let textWidth = (item.label as NSString).size(withAttributes: attributes).width
      let candidate = (textWidth + item.extraContentWidth + horizontalInset).rounded(.up)
      if candidate > widest {
        widest = candidate
      }
    }
    return widest
  }
}

struct LauncherDrawerShell<HeaderExtra: View, BodyContent: View, FooterTrailing: View>: View {
  let title: String
  var headerBadge: String? = nil
  let footerCaption: String?
  let width: CGFloat
  let height: CGFloat
  var bodyTopPadding: CGFloat = 22
  let focus: FocusState<LauncherFocusTarget?>.Binding
  let onClose: @MainActor () -> Void
  @ViewBuilder let headerExtra: () -> HeaderExtra
  @ViewBuilder let bodyContent: () -> BodyContent
  @ViewBuilder let footerTrailing: () -> FooterTrailing

  @Environment(\.kitChrome) private var chrome
  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var increasedContrast: Bool { contrast == .increased }
  private var footerHeight: CGFloat {
    max(44, LauncherShellMetrics.drawerHeight - LauncherShellMetrics.drawerFooterDividerY)
  }

  var body: some View {
    if #available(macOS 26, *), chrome == .window {
      let corners = Edge.Corner.Style.concentric(minimum: .fixed(LauncherShellMetrics.drawerRadius))
      drawer(in: ConcentricRectangle(corners: corners, isUniform: true))
    } else {
      drawer(in: RoundedRectangle(cornerRadius: LauncherShellMetrics.drawerRadius, style: .continuous))
    }
  }

  private func drawer(in shape: some Shape) -> some View {
    VStack(spacing: 0) {
      HStack(alignment: .center, spacing: 12) {
        Text(title)
          .font(.custom(Kit.displayFont, fixedSize: 30))
          .foregroundStyle(palette.textPrimary)
          .lineLimit(1)
          .accessibilityAddTraits(.isHeader)

        Spacer(minLength: 8)

        if let headerBadge, !headerBadge.isEmpty {
          Text(headerBadge)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(palette.textMuted)
            .lineLimit(1)
        }

        LauncherDrawerCloseButton(title: title, onClose: onClose)
          .focused(focus, equals: .drawerClose)
      }
      .frame(height: LauncherShellMetrics.drawerHeaderHeight)
      .padding(.top, LauncherShellMetrics.drawerHeaderY)
      .padding(.bottom, 12)
      .padding(.horizontal, LauncherShellMetrics.drawerMargin)

      headerExtra()

      Rectangle()
        .fill(palette.hairline(increasedContrast: increasedContrast))
        .frame(height: 1)

      ScrollView(.vertical, showsIndicators: true) {
        bodyContent()
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, LauncherShellMetrics.drawerMargin)
          .padding(.top, bodyTopPadding)
          .padding(.bottom, 22)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      Rectangle()
        .fill(palette.hairline(increasedContrast: increasedContrast))
        .frame(height: 1)

      HStack(spacing: 12) {
        if let footerCaption, !footerCaption.isEmpty {
          Text(footerCaption)
            .font(.system(size: 12.5, weight: .regular))
            .foregroundStyle(palette.textMuted)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        footerTrailing()
      }
      .padding(.horizontal, LauncherShellMetrics.drawerMargin)
      .frame(height: footerHeight)
    }
    .frame(width: width, height: height, alignment: .topLeading)
    .background {
      ZStack {
        if !reduceTransparency {
          shape.fill(.regularMaterial)
        }
        LinearGradient(
          colors: [
            palette.drawerTop(reduceTransparency: reduceTransparency),
            palette.drawerBottom(reduceTransparency: reduceTransparency),
          ],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
      }
    }
    .overlay(
      shape.stroke(
        Color(.sRGB, red: 1, green: 1, blue: 1, opacity: increasedContrast ? 0.34 : 0.13),
        lineWidth: 2
      )
    )
    .clipShape(shape)
    .shadow(color: Color(rgba: 0x0000008C), radius: 36, x: -12, y: 0)
  }
}

extension LauncherDrawerShell where HeaderExtra == EmptyView {
  init(
    title: String,
    headerBadge: String? = nil,
    footerCaption: String? = nil,
    width: CGFloat = LauncherShellMetrics.drawerWidth,
    height: CGFloat = LauncherShellMetrics.drawerHeight,
    focus: FocusState<LauncherFocusTarget?>.Binding,
    onClose: @escaping @MainActor () -> Void,
    @ViewBuilder bodyContent: @escaping () -> BodyContent,
    @ViewBuilder footerTrailing: @escaping () -> FooterTrailing
  ) {
    self.init(
      title: title,
      headerBadge: headerBadge,
      footerCaption: footerCaption,
      width: width,
      height: height,
      focus: focus,
      onClose: onClose,
      headerExtra: { EmptyView() },
      bodyContent: bodyContent,
      footerTrailing: footerTrailing
    )
  }
}

private struct LauncherDrawerCloseButton: View {
  let title: String
  let onClose: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false

  var body: some View {
    Button(action: onClose) {
      Image(systemName: "xmark")
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(palette.textPrimary)
        .frame(width: LauncherShellMetrics.drawerCloseSize, height: LauncherShellMetrics.drawerCloseSize)
        .background(
          Circle().fill(Color(.sRGB, red: 1, green: 1, blue: 1, opacity: hovered ? 0.14 : 0.07))
        )
        .overlay(
          Circle().strokeBorder(
            Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.36 : hovered ? 0.28 : 0.16),
            lineWidth: 1
          )
        )
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .help("Close \(title)")
    .accessibilityLabel("Close \(title)")
  }
}

struct LauncherDrawerSectionHeader: View {
  let title: String

  @Environment(\.launcherPalette) private var palette

  var body: some View {
    Text(title.uppercased())
      .font(.custom(Kit.displayFont, fixedSize: 14))
      .tracking(1.3)
      .foregroundStyle(palette.accent)
      .lineLimit(1)
  }
}

struct LauncherDrawerCard<Content: View>: View {
  @ViewBuilder let content: () -> Content

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast

  private var increasedContrast: Bool { contrast == .increased }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.cardRadius, style: .continuous)
    VStack(spacing: 0) {
      Group(subviews: content()) { rows in
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          if index > 0 {
            Rectangle()
              .fill(palette.hairline(increasedContrast: increasedContrast))
              .frame(height: 1)
              .padding(.horizontal, LauncherShellMetrics.cardInset)
          }
          row
        }
      }
    }
    .background(shape.fill(palette.cardFill(increasedContrast: increasedContrast)))
    .clipShape(shape)
    .overlay(
      shape.strokeBorder(palette.cardBorder(increasedContrast: increasedContrast), lineWidth: 1)
    )
  }
}

private struct LauncherHoverBox<Content: View>: View {
  @State private var hovered = false
  @ViewBuilder let content: (Bool) -> Content

  var body: some View {
    content(hovered).onHover { hovered = $0 }
  }
}

struct LauncherDrawerPillButtonStyle: ButtonStyle {
  var width: CGFloat? = nil

  @Environment(\.launcherPalette) private var palette
  @Environment(\.isEnabled) private var enabled
  @Environment(\.colorSchemeContrast) private var contrast

  func makeBody(configuration: Configuration) -> some View {
    LauncherHoverBox { hovered in
      configuration.label
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(palette.textPrimary)
        .lineLimit(1)
        .padding(.horizontal, LauncherShellMetrics.settingsButtonHorizontalInset)
        .frame(
          width: width,
          height: LauncherShellMetrics.settingsButtonHeight,
          alignment: .center
        )
        .background(
          Capsule().fill(
            Color(
              .sRGB,
              red: 1,
              green: 1,
              blue: 1,
              opacity: configuration.isPressed ? 0.16 : hovered && enabled ? 0.12 : 0.065
            )
          )
        )
        .overlay(
          Capsule().strokeBorder(
            Color(
              .sRGB,
              red: 1,
              green: 1,
              blue: 1,
              opacity: contrast == .increased ? 0.36 : hovered && enabled ? 0.28 : 0.16
            ),
            lineWidth: 1
          )
        )
        .opacity(enabled ? 1 : 0.45)
        .contentShape(Capsule())
    }
  }
}

struct LauncherDrawerFooterButton: View {
  let title: String
  let symbolName: String
  let action: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(systemName: symbolName)
          .font(.system(size: 12.5, weight: .medium))
          .accessibilityHidden(true)
        Text(title)
          .font(.system(size: 13, weight: .semibold))
      }
      .foregroundStyle(hovered ? palette.accent : palette.textPrimary)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
  }
}

struct LauncherSwitchToggleStyle: ToggleStyle {
  @Environment(\.launcherPalette) private var palette
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    Button {
      configuration.isOn.toggle()
    } label: {
      Capsule()
        .fill(configuration.isOn ? palette.toggleOn : Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.18))
        .frame(width: 40, height: 22)
        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
          Circle()
            .fill(Color.white)
            .frame(width: 18, height: 18)
            .shadow(color: Color(rgba: 0x0000004D), radius: 1.5, x: 0, y: 1)
            .padding(2)
        }
        .opacity(enabled ? 1 : 0.45)
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isOn)
    .accessibilityRepresentation {
      Toggle(isOn: configuration.$isOn) { configuration.label }
        .toggleStyle(.switch)
    }
  }
}
