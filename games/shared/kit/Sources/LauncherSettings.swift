import SwiftUI

struct LauncherMenuOption: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let label: String
  let enabled: Bool

  init(id: String, label: String, enabled: Bool = true) {
    self.id = id
    self.label = label
    self.enabled = enabled
  }
}

struct LauncherActionLabels: Equatable, Hashable, Sendable {
  let idle: String
  let busy: String?
  let applied: String?
  let disabled: String?

  init(
    idle: String,
    busy: String? = nil,
    applied: String? = nil,
    disabled: String? = nil
  ) {
    self.idle = idle
    self.busy = busy
    self.applied = applied
    self.disabled = disabled
  }

  var measurements: [LauncherButtonMeasurement] {
    var items: [LauncherButtonMeasurement] = [LauncherButtonMeasurement(label: idle)]
    if let busy {
      items.append(LauncherButtonMeasurement(label: busy, extraContentWidth: 18))
    }
    if let applied {
      items.append(LauncherButtonMeasurement(label: applied))
    }
    if let disabled {
      items.append(LauncherButtonMeasurement(label: disabled))
    }
    return items
  }
}

enum LauncherRowActionPhase: Equatable, Hashable, Sendable {
  case idle
  case busy
  case applied
  case disabled
}

struct LauncherSettingsRow: Identifiable {
  enum Kind {
    case toggle(isOn: Bool, enabled: Bool = true, onChange: @MainActor (Bool) -> Void)
    case menu(
      options: [LauncherMenuOption],
      selectionID: String,
      enabled: Bool = true,
      onSelect: @MainActor (String) -> Void
    )
    case action(
      labels: LauncherActionLabels,
      phase: LauncherRowActionPhase = .idle,
      onTap: @MainActor () -> Void
    )
    case value(text: String? = nil, symbolName: String? = nil, tone: LauncherTone = .accent)
    case custom(AnyView)
  }

  let id: String
  let title: String
  let subtitle: String?
  let error: String?
  let dimmed: Bool
  let kind: Kind

  init(
    id: String,
    title: String,
    subtitle: String? = nil,
    error: String? = nil,
    dimmed: Bool = false,
    kind: Kind
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.error = error
    self.dimmed = dimmed
    self.kind = kind
  }

  var actionMeasurements: [LauncherButtonMeasurement] {
    switch kind {
    case .action(let labels, _, _):
      return labels.measurements
    case .toggle, .menu, .value, .custom:
      return []
    }
  }
}

struct LauncherSettingsSection: Identifiable {
  let id: String
  let title: String
  let rows: [LauncherSettingsRow]

  init(id: String, title: String, rows: [LauncherSettingsRow]) {
    self.id = id
    self.title = title
    self.rows = rows
  }
}

struct LauncherSettingsTab: Identifiable {
  let id: String
  let title: String
  let symbolName: String
  let minimumButtonWidth: CGFloat
  let sections: [LauncherSettingsSection]

  init(
    id: String,
    title: String,
    symbolName: String,
    minimumButtonWidth: CGFloat = 96,
    sections: [LauncherSettingsSection]
  ) {
    self.id = id
    self.title = title
    self.symbolName = symbolName
    self.minimumButtonWidth = minimumButtonWidth
    self.sections = sections
  }

  @MainActor
  var menuWidth: CGFloat {
    let font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)
    let attributes: [NSAttributedString.Key: Any] = [.font: font]
    let paddingAndChevron: CGFloat = 2 * 12 + 10 + 12
    var width: CGFloat = 122
    for section in sections {
      for row in section.rows {
        guard case .menu(let options, _, _, _) = row.kind else { continue }
        for option in options {
          let labelWidth = (option.label as NSString).size(withAttributes: attributes).width
          width = max(width, ceil(labelWidth + paddingAndChevron))
          if width >= 214 { return 214 }
        }
      }
    }
    return width
  }

  var allActionMeasurements: [LauncherButtonMeasurement] {
    sections.flatMap { section in
      section.rows.flatMap(\.actionMeasurements)
    }
  }
}

struct LauncherSettingsModel {
  let sourceBadge: String?
  let footerCaption: String
  let tabs: [LauncherSettingsTab]

  init(
    sourceBadge: String? = nil,
    footerCaption: String = "Changes apply on next launch",
    tabs: [LauncherSettingsTab]
  ) {
    self.sourceBadge = sourceBadge
    self.footerCaption = footerCaption
    self.tabs = tabs
  }
}

struct LauncherSettingsDrawerView: View {
  let model: LauncherSettingsModel
  @Binding var selectedTabID: String
  let width: CGFloat
  let height: CGFloat
  let focus: FocusState<LauncherFocusTarget?>.Binding
  let onClose: @MainActor () -> Void
  let onOpenLegal: @MainActor () -> Void

  private var activeTab: LauncherSettingsTab? {
    model.tabs.first(where: { $0.id == selectedTabID }) ?? model.tabs.first
  }

  var body: some View {
    LauncherDrawerShell(
      title: "Settings",
      headerBadge: model.sourceBadge,
      footerCaption: model.footerCaption,
      width: width,
      height: height,
      bodyTopPadding: 20,
      focus: focus,
      onClose: onClose,
      headerExtra: {
        LauncherSettingsTabBar(
          tabs: model.tabs,
          selectedTabID: activeTab?.id ?? "",
          onSelect: { selectedTabID = $0 }
        )
      },
      bodyContent: {
        if let activeTab {
          let menuWidth = activeTab.menuWidth
          let buttonWidth = LauncherButtonWidthMeasurer.uniformWidth(
            for: activeTab.allActionMeasurements,
            minimum: activeTab.minimumButtonWidth
          )
          VStack(alignment: .leading, spacing: LauncherShellMetrics.drawerSectionGap) {
            ForEach(activeTab.sections) { section in
              VStack(alignment: .leading, spacing: LauncherShellMetrics.drawerSectionHeaderGap) {
                LauncherDrawerSectionHeader(title: section.title)
                LauncherDrawerCard {
                  ForEach(section.rows) { row in
                    LauncherSettingsRowView(row: row, actionButtonWidth: buttonWidth, menuWidth: menuWidth)
                  }
                }
              }
            }
          }
        }
      },
      footerTrailing: {
        LauncherDrawerFooterButton(
          title: "Legal info",
          symbolName: "info.circle",
          action: onOpenLegal
        )
      }
    )
  }
}

private struct LauncherSettingsTabBar: View {
  let tabs: [LauncherSettingsTab]
  let selectedTabID: String
  let onSelect: @MainActor (String) -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 0) {
      ForEach(tabs) { tab in
        let selected = tab.id == selectedTabID
        Button {
          onSelect(tab.id)
        } label: {
          VStack(spacing: 6) {
            Image(systemName: tab.symbolName)
              .font(.system(size: 16, weight: .medium))
              .foregroundStyle(selected ? palette.textPrimary : palette.textMuted)
              .accessibilityHidden(true)
            Text(tab.title)
              .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
              .foregroundStyle(selected ? palette.textPrimary : palette.textMuted)
              .lineLimit(1)
              .minimumScaleFactor(0.8)
          }
          .frame(maxWidth: .infinity)
          .frame(height: LauncherShellMetrics.drawerTabsHeight)
          .background {
            if selected {
              LinearGradient(
                colors: [
                  palette.accent.opacity(0.05),
                  palette.accent.opacity(0.18),
                ],
                startPoint: .top,
                endPoint: .bottom
              )
            }
          }
          .overlay(alignment: .bottom) {
            if selected {
              Rectangle()
                .fill(palette.accent)
                .frame(height: 2)
            }
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(.horizontal, LauncherShellMetrics.drawerTabsX)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selectedTabID)
  }
}

private struct LauncherSettingsRowView: View {
  let row: LauncherSettingsRow
  let actionButtonWidth: CGFloat
  let menuWidth: CGFloat

  @Environment(\.launcherPalette) private var palette

  var body: some View {
    HStack(alignment: .center, spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text(row.title)
          .font(.system(size: 15, weight: .semibold))
          .foregroundStyle(row.dimmed ? palette.textMuted : palette.textPrimary)
          .fixedSize(horizontal: false, vertical: true)

        if let error = row.error, !error.isEmpty {
          Text(error)
            .font(.system(size: 12.5, weight: .regular))
            .lineSpacing(2)
            .foregroundStyle(palette.danger)
            .fixedSize(horizontal: false, vertical: true)
        } else if let subtitle = row.subtitle, !subtitle.isEmpty {
          Text(subtitle)
            .font(.system(size: 12.5, weight: .regular))
            .lineSpacing(2)
            .foregroundStyle(palette.textMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      controlView
    }
    .padding(.horizontal, LauncherShellMetrics.cardInset)
    .padding(.vertical, 11)
    .frame(minHeight: LauncherShellMetrics.rowMinHeight)
  }

  @ViewBuilder
  private var controlView: some View {
    switch row.kind {
    case .toggle(let isOn, let enabled, let onChange):
      Toggle(
        row.title,
        isOn: Binding(
          get: { isOn },
          set: { onChange($0) }
        )
      )
      .toggleStyle(LauncherSwitchToggleStyle())
      .labelsHidden()
      .disabled(!enabled)

    case .menu(let options, let selectionID, let enabled, let onSelect):
      LauncherMenuControl(
        width: menuWidth,
        id: row.id,
        title: row.title,
        options: options,
        selectionID: selectionID,
        enabled: enabled,
        onSelect: onSelect
      )

    case .action(let labels, let phase, let onTap):
      actionButton(labels: labels, phase: phase, onTap: onTap)

    case .value(let text, let symbolName, let tone):
      HStack(spacing: 8) {
        if let text, !text.isEmpty {
          Text(text)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(palette.textMuted)
            .monospacedDigit()
            .lineLimit(1)
        }
        if let symbolName {
          Image(systemName: symbolName)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(tone.color(in: palette))
            .accessibilityHidden(true)
        }
      }

    case .custom(let view):
      view
    }
  }

  @ViewBuilder
  private func actionButton(
    labels: LauncherActionLabels,
    phase: LauncherRowActionPhase,
    onTap: @escaping @MainActor () -> Void
  ) -> some View {
    switch phase {
    case .idle:
      Button(labels.idle, action: onTap)
        .buttonStyle(LauncherDrawerPillButtonStyle(width: actionButtonWidth))

    case .busy:
      Button(action: {}) {
        HStack(spacing: 6) {
          LauncherSpinnerView(size: 12, color: palette.accent)
          Text(labels.busy ?? labels.idle)
        }
      }
      .buttonStyle(LauncherDrawerPillButtonStyle(width: actionButtonWidth))
      .disabled(true)

    case .applied:
      Button(labels.applied ?? labels.idle, action: {})
        .buttonStyle(LauncherDrawerPillButtonStyle(width: actionButtonWidth))
        .disabled(true)

    case .disabled:
      Button(labels.disabled ?? labels.idle, action: {})
        .buttonStyle(LauncherDrawerPillButtonStyle(width: actionButtonWidth))
        .disabled(true)
    }
  }
}

struct LauncherMenuAnchor: PreferenceKey {
  typealias Value = Menu?
  struct Menu {
    let id: String
    let bounds: Anchor<CGRect>
    let options: [LauncherMenuOption]
    let selectionID: String
    let onSelect: @MainActor (String) -> Void
  }

  static var defaultValue: Value { nil }

  static func reduce(value: inout Value, nextValue: () -> Value) {
    value = nextValue() ?? value
  }
}

struct LauncherMenuControl: View {
  let width: CGFloat
  let id: String
  let title: String
  let options: [LauncherMenuOption]
  let selectionID: String
  let enabled: Bool
  let onSelect: @MainActor (String) -> Void

  @EnvironmentObject private var navigation: LauncherNavigationState
  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false
  @FocusState private var focused: Bool
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    let open = navigation.settingsMenuID == id
    let available = isEnabled && enabled && options.contains(where: \.enabled)
    let hovering = hovered && available
    let selectedLabel = options.first(where: { $0.id == selectionID })?.label ?? selectionID
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.controlRadius, style: .continuous)
    let border = Color.white.opacity(contrast == .increased ? 0.4 : hovering ? 0.26 : 0.14)
    Button {
      navigation.settingsMenuID = id
    } label: {
      HStack(spacing: 10) {
        Text(selectedLabel)
          .truncationMode(.middle)
          .foregroundStyle(palette.textPrimary)
          .monospacedDigit()
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 10, weight: .medium))
          .foregroundStyle(palette.textMuted)
          .accessibilityHidden(true)
      }
      .font(.system(size: 14, weight: .medium))
      .padding(.horizontal, 12)
      .frame(width: width, height: 32)
      .background(shape.fill(open ? palette.toggleOn.opacity(0.45) : Color.black.opacity(hovering ? 0.42 : 0.32)))
      .overlay(shape.strokeBorder(open || focused ? palette.accent : border, lineWidth: focused ? 2 : 1))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .focused($focused)
    .focusEffectDisabled()
    .help(selectedLabel)
    .disabled(!available)
    .opacity(available ? 1 : 0.45)
    .onHover { hovered = $0 }
    .accessibilityLabel(title)
    .accessibilityValue(selectedLabel)
    .anchorPreference(key: LauncherMenuAnchor.self, value: .bounds) { bounds in
      open && available
        ? .init(id: id, bounds: bounds, options: options, selectionID: selectionID, onSelect: onSelect)
        : nil
    }
    .onChange(of: open) { _, isOpen in
      if !isOpen && available { focused = true }
    }
    .onChange(of: available) { _, isAvailable in
      if open && !isAvailable { navigation.settingsMenuID = nil }
    }
    .onDisappear {
      if navigation.settingsMenuID == id { navigation.settingsMenuID = nil }
    }
  }
}

struct LauncherSettingsMenuPanel: View {
  let menu: LauncherMenuAnchor.Menu
  let trigger: CGRect
  let height: CGFloat

  @EnvironmentObject private var navigation: LauncherNavigationState
  @Environment(\.launcherPalette) private var palette
  @State private var highlighted: String?
  @FocusState private var focusedRow: String?
  @FocusState private var focused: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.cardRadius, style: .continuous)
    let width = trigger.width >= 320 ? trigger.width : min(320, max(164, trigger.width, LauncherButtonWidthMeasurer.uniformWidth(
      for: menu.options.map { LauncherButtonMeasurement(label: $0.label, extraContentWidth: 48) }
    )))
    let place = Self.placement(options: menu.options.count, trigger: trigger, height: height)
    ScrollViewReader { reader in
      ScrollView {
        VStack(spacing: 0) {
          ForEach(menu.options) { option in
            row(option)
          }
        }
      }
      .scrollBounceBehavior(.basedOnSize)
      .focusable()
      .focused($focused)
      .focusEffectDisabled()
      .onAppear {
        focused = true
        reader.scrollTo(menu.selectionID, anchor: .center)
      }
      .onKeyPress(keys: [.upArrow, .downArrow, .return]) { press in
        let enabled = menu.options.filter(\.enabled)
        guard !enabled.isEmpty else { return .ignored }
        let index = enabled.firstIndex { $0.id == (focusedRow ?? highlighted ?? menu.selectionID) }
        if press.key == .return {
          if let index { select(enabled[index]) }
        } else {
          let down = press.key == .downArrow
          let next = (index ?? (down ? -1 : 0)) + (down ? 1 : -1)
          let id = enabled[(next + enabled.count) % enabled.count].id
          focusedRow = id
          highlighted = id
          reader.scrollTo(id)
        }
        return .handled
      }
    }
    .padding(6)
    .frame(width: width, height: place.height)
    .background(shape.fill(palette.drawerTopRGB.color()))
    .clipShape(shape)
    .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
    .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
    .offset(x: trigger.maxX - width, y: place.y)
  }

  static func placement(options: Int, trigger: CGRect, height: CGFloat) -> (y: CGFloat, height: CGFloat) {
    let wanted = min(300, CGFloat(options) * 32 + 12)
    let gap: CGFloat = 7
    let margin: CGFloat = 12
    let below = height - margin - trigger.maxY - gap
    let above = trigger.minY - gap - margin
    if wanted <= below || below >= above {
      return (trigger.maxY + gap, max(0, min(wanted, below)))
    }
    let shown = max(0, min(wanted, above))
    return (trigger.minY - gap - shown, shown)
  }

  private func row(_ option: LauncherMenuOption) -> some View {
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.controlInnerRadius, style: .continuous)
    let selected = option.id == menu.selectionID
    let tint = selected ? palette.toggleOn.opacity(0.34) : Color.clear
    return Button {
      select(option)
    } label: {
      HStack {
        Text(option.label)
          .lineLimit(1)
          .truncationMode(.middle)
          .help(option.label)
        Spacer(minLength: 4)
        if selected {
          Image(systemName: "checkmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(palette.accent)
        }
      }
      .font(.system(size: 14, weight: .medium))
      .foregroundStyle(palette.textPrimary)
      .padding(.horizontal, 11)
      .frame(height: 32)
      .background(highlighted == option.id ? Color.white.opacity(0.1) : .clear)
      .background(tint)
      .clipShape(shape)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focused($focusedRow, equals: option.id)
    .focusEffectDisabled()
    .overlay(shape.strokeBorder(focusedRow == option.id ? palette.accent : .clear, lineWidth: 2))
    .disabled(!option.enabled)
    .opacity(option.enabled ? 1 : 0.45)
    .onHover { inside in
      if inside && option.enabled { highlighted = option.id }
      else if highlighted == option.id { highlighted = nil }
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func select(_ option: LauncherMenuOption) {
    navigation.settingsMenuID = nil
    menu.onSelect(option.id)
  }
}
