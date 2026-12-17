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
                    LauncherSettingsRowView(row: row, actionButtonWidth: buttonWidth)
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

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast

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
      LauncherSettingsMenuControl(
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

private struct LauncherSettingsMenuControl: View {
  let options: [LauncherMenuOption]
  let selectionID: String
  let enabled: Bool
  let onSelect: @MainActor (String) -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false

  private var selectedLabel: String {
    options.first(where: { $0.id == selectionID })?.label ?? selectionID
  }

  var body: some View {
    MenuButtonCore(items: {
      options.map { option in
        KitMenuItem(
          title: option.label,
          enabled: option.enabled,
          checked: option.id == selectionID
        ) {
          MainActor.assumeIsolated {
            onSelect(option.id)
          }
        }
      }
    }) {
      HStack(spacing: 10) {
        Text(selectedLabel)
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(palette.textPrimary)
          .monospacedDigit()
          .lineLimit(1)
        Spacer(minLength: 6)
        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(palette.textMuted)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 12)
      .frame(minWidth: 112, minHeight: 32, maxHeight: 32)
      .background(
        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(
          Color(.sRGB, red: 0, green: 0, blue: 0, opacity: hovered && enabled ? 0.36 : 0.28)
        )
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(
          Color(
            .sRGB,
            red: 1,
            green: 1,
            blue: 1,
            opacity: contrast == .increased ? 0.36 : hovered && enabled ? 0.26 : 0.14
          ),
          lineWidth: 1
        )
      )
      .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .opacity(enabled ? 1 : 0.45)
    .onHover { hovered = $0 }
    .accessibilityLabel(selectedLabel)
  }
}
