import AppKit
import SwiftUI

enum LauncherStatusIndicator: Equatable, Hashable, Sendable {
  case dot
  case dash
  case spinner
}

struct LauncherStageStatus: Equatable, Hashable, Sendable {
  let indicator: LauncherStatusIndicator
  let label: String
  let tone: LauncherTone
  let badge: String?

  init(
    indicator: LauncherStatusIndicator = .dot,
    label: String,
    tone: LauncherTone = .accent,
    badge: String? = nil
  ) {
    self.indicator = indicator
    self.label = label
    self.tone = tone
    self.badge = badge
  }
}

enum LauncherStageHeader: Equatable, Hashable, Sendable {
  case logo
  case heading(String, trailingMetric: String? = nil)
}

struct LauncherSummaryChip: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let symbolName: String
  let text: String
}

struct LauncherSourceCard: Identifiable {
  let id: String
  let title: String
  let symbolName: String
  let selected: Bool
  let enabled: Bool
  let select: @MainActor () -> Void

  init(
    id: String,
    title: String,
    symbolName: String,
    selected: Bool,
    enabled: Bool = true,
    select: @escaping @MainActor () -> Void
  ) {
    self.id = id
    self.title = title
    self.symbolName = symbolName
    self.selected = selected
    self.enabled = enabled
    self.select = select
  }
}

struct LauncherCommandBox {
  let command: String
  let copied: Bool
  let copy: @MainActor () -> Void

  init(command: String, copied: Bool = false, copy: @escaping @MainActor () -> Void) {
    self.command = command
    self.copied = copied
    self.copy = copy
  }
}

struct LauncherFileCheckRow: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let filename: String
  let statusText: String
  let state: StepState
}

struct LauncherProgressStep: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let title: String
  let state: StepState
}

struct LauncherProgressBlock: Equatable, Hashable, Sendable {
  let fraction: Double?
  let detail: String?
  let steps: [LauncherProgressStep]

  init(fraction: Double? = nil, detail: String? = nil, steps: [LauncherProgressStep] = []) {
    self.fraction = fraction
    self.detail = detail
    self.steps = steps
  }
}

struct LauncherSessionBlock: Equatable, Hashable, Sendable {
  let elapsedText: String
  let active: Bool

  init(elapsedText: String, active: Bool = true) {
    self.elapsedText = elapsedText
    self.active = active
  }
}

struct LauncherInlinePill {
  enum Kind: Equatable, Sendable {
    case action
    case patchNotes
    case verified
  }

  let title: String
  let symbolName: String?
  let kind: Kind
  let enabled: Bool
  let action: (@MainActor () -> Void)?

  init(
    title: String,
    symbolName: String? = nil,
    kind: Kind = .action,
    enabled: Bool = true,
    action: (@MainActor () -> Void)? = nil
  ) {
    self.title = title
    self.symbolName = symbolName
    self.kind = kind
    self.enabled = enabled
    self.action = action
  }
}

struct LauncherStageState {
  let status: LauncherStageStatus
  let header: LauncherStageHeader
  let headline: String?
  let bodyText: String?
  let bodyTone: LauncherTone
  let footnoteText: String?
  let summaryChips: [LauncherSummaryChip]
  let sourceCards: [LauncherSourceCard]
  let commandBox: LauncherCommandBox?
  let fileChecks: [LauncherFileCheckRow]
  let progress: LauncherProgressBlock?
  let session: LauncherSessionBlock?
  let inlinePill: LauncherInlinePill?
  let pinnedContent: AnyView?
  let customContent: AnyView?

  init(
    status: LauncherStageStatus,
    header: LauncherStageHeader,
    headline: String? = nil,
    bodyText: String? = nil,
    bodyTone: LauncherTone = .muted,
    footnoteText: String? = nil,
    summaryChips: [LauncherSummaryChip] = [],
    sourceCards: [LauncherSourceCard] = [],
    commandBox: LauncherCommandBox? = nil,
    fileChecks: [LauncherFileCheckRow] = [],
    progress: LauncherProgressBlock? = nil,
    session: LauncherSessionBlock? = nil,
    inlinePill: LauncherInlinePill? = nil,
    pinnedContent: AnyView? = nil,
    customContent: AnyView? = nil
  ) {
    self.status = status
    self.header = header
    self.headline = headline
    self.bodyText = bodyText
    self.bodyTone = bodyTone
    self.footnoteText = footnoteText
    self.summaryChips = summaryChips
    self.sourceCards = sourceCards
    self.commandBox = commandBox
    self.fileChecks = fileChecks
    self.progress = progress
    self.session = session
    self.inlinePill = inlinePill
    self.pinnedContent = pinnedContent
    self.customContent = customContent
  }
}

struct LauncherActionIcon: Equatable, Hashable, Sendable {
  enum Placement: Equatable, Hashable, Sendable {
    case leading
    case trailing
  }

  let symbolName: String
  let placement: Placement

  init(_ symbolName: String, placement: Placement = .leading) {
    self.symbolName = symbolName
    self.placement = placement
  }
}

struct LauncherPrimaryAction {
  enum Style: Equatable, Sendable {
    case accent
    case destructive
  }

  enum Kind {
    case button(
      title: String,
      icon: LauncherActionIcon? = nil,
      style: Style = .accent,
      enabled: Bool = true,
      action: @MainActor () -> Void
    )
    case busy(label: String)
  }

  let kind: Kind

  static func button(
    _ title: String,
    icon: LauncherActionIcon? = nil,
    style: Style = .accent,
    enabled: Bool = true,
    action: @escaping @MainActor () -> Void
  ) -> LauncherPrimaryAction {
    LauncherPrimaryAction(kind: .button(title: title, icon: icon, style: style, enabled: enabled, action: action))
  }

  static func busy(_ label: String) -> LauncherPrimaryAction {
    LauncherPrimaryAction(kind: .busy(label: label))
  }
}

struct LauncherAuxiliaryIconAction {
  let symbolName: String
  let accessibilityLabel: String
  let enabled: Bool
  let action: @MainActor () -> Void

  init(
    symbolName: String,
    accessibilityLabel: String,
    enabled: Bool = true,
    action: @escaping @MainActor () -> Void
  ) {
    self.symbolName = symbolName
    self.accessibilityLabel = accessibilityLabel
    self.enabled = enabled
    self.action = action
  }
}

struct LauncherSecondaryAction {
  let title: String
  let width: CGFloat
  let enabled: Bool
  let action: @MainActor () -> Void

  init(
    title: String,
    width: CGFloat = LauncherShellMetrics.secondaryActionWidth,
    enabled: Bool = true,
    action: @escaping @MainActor () -> Void
  ) {
    self.title = title
    self.width = width
    self.enabled = enabled
    self.action = action
  }
}

struct LauncherActionBar {
  let primary: LauncherPrimaryAction
  let auxiliaryIcon: LauncherAuxiliaryIconAction?
  let secondary: LauncherSecondaryAction?

  init(
    primary: LauncherPrimaryAction,
    auxiliaryIcon: LauncherAuxiliaryIconAction? = nil,
    secondary: LauncherSecondaryAction? = nil
  ) {
    self.primary = primary
    self.auxiliaryIcon = auxiliaryIcon
    self.secondary = secondary
  }
}

struct LauncherStageColumnView: View {
  let profile: LauncherProfile
  let stage: LauncherStageState
  let actions: LauncherActionBar
  let stageWidth: CGFloat
  let actionY: CGFloat
  let footerY: CGFloat
  let focus: FocusState<LauncherFocusTarget?>.Binding
  let onOpenLegal: @MainActor () -> Void
  let onOpenPatchNotes: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette

  private var headerTopY: CGFloat {
    switch stage.header {
    case .logo: return LauncherShellMetrics.logoY
    case .heading: return LauncherShellMetrics.headingY
    }
  }

  private var headerSpacing: CGFloat {
    switch stage.header {
    case .logo: return LauncherShellMetrics.bodyOffsetBelowLogo
    case .heading: return 14
    }
  }

  var body: some View {
    ZStack(alignment: .topLeading) {
      LauncherStageStatusRow(status: stage.status)
        .frame(width: stageWidth, height: LauncherShellMetrics.statusHeight, alignment: .leading)
        .offset(y: LauncherShellMetrics.statusY)

      VStack(alignment: .leading, spacing: 0) {
        if let pinnedContent = stage.pinnedContent {
          headerView.padding(.bottom, headerSpacing)
          pinnedContent.padding(.bottom, 14)
        }
        ScrollView(.vertical, showsIndicators: false) {
          VStack(alignment: .leading, spacing: headerSpacing) {
            if stage.pinnedContent == nil {
              headerView
            }
            stageBodyContent
              .frame(width: stageWidth, alignment: .leading)
          }
          .padding(.bottom, 12)
        }
      }
      .frame(width: stageWidth, height: actionY - headerTopY - 12, alignment: .topLeading)
      .offset(y: headerTopY)

      LauncherActionBarView(actions: actions)
        .frame(width: stageWidth, height: LauncherShellMetrics.actionsHeight, alignment: .leading)
        .offset(y: actionY)

      LauncherStageFooterView(
        domain: profile.footerDomain,
        focus: focus,
        onOpenLegal: onOpenLegal
      )
      .frame(width: stageWidth, height: LauncherShellMetrics.footerHeight, alignment: .leading)
      .offset(y: footerY)
    }
    .frame(width: stageWidth, alignment: .topLeading)
  }

  private var headerView: some View {
    stageHeader
      .frame(width: stageWidth, alignment: .leading)
      .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder
  private var stageHeader: some View {
    switch stage.header {
    case .logo:
      LauncherWordmarkView(profile: profile)
    case .heading(let title, let trailingMetric):
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(title)
          .font(.custom(Kit.displayFont, fixedSize: 42))
          .foregroundStyle(palette.textPrimary)
          .lineLimit(2)
          .minimumScaleFactor(0.8)
          .accessibilityAddTraits(.isHeader)
        if let trailingMetric {
          Spacer(minLength: 0)
          Text(trailingMetric)
            .font(.custom(Kit.displayFont, fixedSize: 28))
            .monospacedDigit()
            .fixedSize()
            .foregroundStyle(palette.textPrimary)
        }
      }
    }
  }

  @ViewBuilder
  private var stageBodyContent: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !stage.sourceCards.isEmpty {
        LauncherSourceCardGrid(cards: stage.sourceCards)
          .padding(.bottom, 18)
      }

      if let headline = stage.headline {
        Text(headline)
          .font(.system(size: 16, weight: .regular))
          .foregroundStyle(palette.textPrimary.opacity(0.92))
          .fixedSize(horizontal: false, vertical: true)
          .padding(.bottom, 12)
      }

      if !stage.summaryChips.isEmpty {
        HStack(spacing: 16) {
          ForEach(stage.summaryChips) { chip in
            HStack(spacing: 6) {
              Image(systemName: chip.symbolName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
              Text(chip.text)
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(palette.textMuted)
                .monospacedDigit()
                .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
          }
        }
        .padding(.bottom, 14)
      }

      if let session = stage.session {
        LauncherSessionView(session: session)
          .padding(.top, 4)
          .padding(.bottom, 14)
      }

      if let bodyText = stage.bodyText {
        let isOffer = stage.inlinePill?.kind == .patchNotes
        Text(bodyText)
          .font(.system(size: isOffer ? 16 : 14.5, weight: .regular))
          .lineSpacing(4)
          .foregroundStyle(stage.bodyTone.color(in: palette))
          .fixedSize(horizontal: false, vertical: true)
          .padding(.bottom, 14)
          .frame(minHeight: isOffer ? LauncherShellMetrics.patchNotesCopyHeight : nil, alignment: .topLeading)
      }

      if let footnoteText = stage.footnoteText {
        Text(footnoteText)
          .font(.system(size: 13, weight: .regular))
          .foregroundStyle(palette.textMuted.opacity(0.75))
          .fixedSize(horizontal: false, vertical: true)
          .padding(.bottom, 14)
      }

      if let commandBox = stage.commandBox {
        LauncherCommandBoxView(box: commandBox)
          .padding(.top, 4)
          .padding(.bottom, 14)
      }

      if !stage.fileChecks.isEmpty {
        LauncherFileChecksListView(rows: stage.fileChecks)
          .padding(.bottom, 14)
      }

      if let progress = stage.progress {
        LauncherProgressBlockView(progress: progress)
          .padding(.top, 4)
          .padding(.bottom, 14)
      }

      if let inlinePill = stage.inlinePill {
        LauncherInlinePillView(
          pill: inlinePill,
          focus: focus,
          onOpenPatchNotes: onOpenPatchNotes
        )
        .padding(.top, 8)
        .padding(.bottom, 12)
      }

      if let customContent = stage.customContent {
        customContent
          .padding(.top, 4)
      }
    }
  }
}

private struct LauncherStageStatusRow: View {
  let status: LauncherStageStatus

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    HStack(spacing: 10) {
      HStack(spacing: 8) {
        statusIndicator
        Text(status.label.uppercased())
          .font(.custom(Kit.displayFont, fixedSize: 15))
          .tracking(1.7)
          .foregroundStyle(palette.textPrimary)
          .lineLimit(1)
      }

      Spacer(minLength: 8)

      if let badge = status.badge, !badge.isEmpty {
        Text(badge)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(palette.textMuted)
          .lineLimit(1)
          .padding(.horizontal, 12)
          .frame(height: 24)
          .background(Capsule().fill(Color(rgba: 0xFFFFFF0D)))
          .overlay(
            Capsule().strokeBorder(
              Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.34 : 0.16),
              lineWidth: 1
            )
          )
      }
    }
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder
  private var statusIndicator: some View {
    let color = status.tone.color(in: palette)
    switch status.indicator {
    case .dot:
      Circle()
        .fill(color)
        .frame(width: 7, height: 7)
        .accessibilityHidden(true)
    case .dash:
      Capsule()
        .fill(color)
        .frame(width: 14, height: 2)
        .accessibilityHidden(true)
    case .spinner:
      LauncherSpinnerView(size: 13, color: color)
    }
  }
}

private struct LauncherWordmarkView: View {
  let profile: LauncherProfile

  @Environment(\.launcherPalette) private var palette

  var body: some View {
    let box = profile.artwork.logoBox
    Group {
      if let image = Kit.art(profile.artwork.logoResource) {
        if let crop = profile.artwork.logoCropRect {
          Color.clear
            .overlay(alignment: .topLeading) {
              Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: crop.width, height: crop.height)
                .offset(x: crop.minX, y: crop.minY)
            }
            .frame(width: box.width, height: box.height, alignment: .topLeading)
            .clipped()
        } else {
          Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: box.width, height: box.height, alignment: .leading)
        }
      } else {
        Text(profile.displayName.uppercased())
          .font(.custom(Kit.displayFont, fixedSize: 42))
          .tracking(2.0)
          .foregroundStyle(palette.textPrimary)
          .frame(height: box.height, alignment: .leading)
      }
    }
    .accessibilityElement()
    .accessibilityLabel(profile.displayName)
    .accessibilityAddTraits(.isHeader)
  }
}

private struct LauncherSourceCardGrid: View {
  let cards: [LauncherSourceCard]

  var body: some View {
    HStack(spacing: 10) {
      ForEach(cards) { card in
        LauncherSourceCardView(card: card)
      }
    }
  }
}

private struct LauncherSourceCardView: View {
  let card: LauncherSourceCard

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false

  var body: some View {
    let hovered = self.hovered && card.enabled
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.cardRadius, style: .continuous)
    Button(action: card.select) {
      VStack(spacing: 10) {
        Image(systemName: card.symbolName)
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(card.selected ? palette.accent : palette.textMuted)
          .accessibilityHidden(true)
        Text(card.title)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(card.selected ? palette.textPrimary : palette.textMuted)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
      }
      .frame(maxWidth: .infinity)
      .frame(height: 82)
      .background(
        shape.fill(
          card.selected
            ? palette.accent.opacity(0.14)
            : Color(.sRGB, red: 1, green: 1, blue: 1, opacity: hovered ? 0.09 : 0.055)
        )
      )
      .overlay(
        shape.strokeBorder(
          card.selected
            ? palette.accent
            : Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.32 : hovered ? 0.22 : 0.12),
          lineWidth: card.selected ? 1.5 : 1
        )
      )
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .disabled(!card.enabled)
    .opacity(card.enabled ? 1 : 0.45)
    .onHover { self.hovered = $0 }
    .accessibilityAddTraits(card.selected ? .isSelected : [])
  }
}

private struct LauncherCommandBoxView: View {
  let box: LauncherCommandBox

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.cardRadius, style: .continuous)
    HStack(spacing: 10) {
      Text(box.command)
        .font(.system(size: 13.5, weight: .medium, design: .monospaced))
        .foregroundStyle(palette.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)

      Button(action: box.copy) {
        Image(systemName: box.copied ? "checkmark" : "doc.on.doc")
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(box.copied ? palette.good : palette.accent)
          .frame(width: 28, height: 28)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(box.copied ? "Copied" : "Copy command")
      .accessibilityLabel(box.copied ? "Command copied" : "Copy command")
    }
    .padding(.horizontal, 14)
    .frame(height: 48)
    .background(shape.fill(Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.055)))
    .overlay(
      shape.strokeBorder(
        Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.34 : 0.14),
        lineWidth: 1
      )
    )
  }
}

private struct LauncherFileChecksListView: View {
  let rows: [LauncherFileCheckRow]

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
        if index > 0 {
          Rectangle()
            .fill(palette.hairline(increasedContrast: contrast == .increased))
            .frame(height: 1)
        }
        HStack(spacing: 10) {
          Image(systemName: "doc")
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(palette.textMuted)
            .accessibilityHidden(true)
          Text(row.filename)
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(palette.textPrimary)
            .lineLimit(1)
          Spacer(minLength: 8)
          Text(row.statusText)
            .font(.system(size: 12.5, weight: .regular))
            .foregroundStyle(row.state == .failed ? palette.danger : palette.textMuted)
            .lineLimit(1)
          stepIndicator(for: row.state)
        }
        .frame(height: 44)
        .accessibilityElement(children: .combine)
      }
    }
  }

  @ViewBuilder
  private func stepIndicator(for state: StepState) -> some View {
    switch state {
    case .pending:
      Circle()
        .strokeBorder(palette.textMuted.opacity(0.65), lineWidth: 1.25)
        .frame(width: 15, height: 15)
        .accessibilityHidden(true)
    case .current:
      LauncherSpinnerView(size: 14, color: palette.accent)
    case .done:
      Image(systemName: "checkmark.circle")
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(palette.good)
        .accessibilityHidden(true)
    case .failed:
      Image(systemName: "exclamationmark.triangle")
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(palette.danger)
        .accessibilityHidden(true)
    }
  }
}

private struct LauncherProgressBlockView: View {
  let progress: LauncherProgressBlock

  @Environment(\.launcherPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      LauncherStageProgressBar(fraction: progress.fraction)

      if let detail = progress.detail, !detail.isEmpty {
        Text(detail)
          .font(.system(size: 12.5, weight: .regular))
          .foregroundStyle(palette.textMuted)
          .monospacedDigit()
          .fixedSize(horizontal: false, vertical: true)
      }

      if !progress.steps.isEmpty {
        VStack(alignment: .leading, spacing: 10) {
          ForEach(progress.steps) { step in
            HStack(spacing: 10) {
              progressStepIcon(step.state)
              Text(step.title)
                .font(.system(size: 13.5, weight: step.state == .current ? .semibold : .regular))
                .foregroundStyle(stepTextColor(step.state))
                .lineLimit(2)
            }
            .accessibilityElement(children: .combine)
          }
        }
      }
    }
  }

  @ViewBuilder
  private func progressStepIcon(_ state: StepState) -> some View {
    Group {
      switch state {
      case .done:
        Image(systemName: "checkmark")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(palette.textMuted)
      case .current:
        Image(systemName: "diamond")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(palette.accent)
      case .pending:
        Circle()
          .strokeBorder(palette.textMuted.opacity(0.6), lineWidth: 1.25)
          .frame(width: 11, height: 11)
      case .failed:
        Image(systemName: "exclamationmark.triangle")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(palette.danger)
      }
    }
    .frame(width: 15, height: 15)
    .accessibilityHidden(true)
  }

  private func stepTextColor(_ state: StepState) -> Color {
    switch state {
    case .current: return palette.textPrimary
    case .failed: return palette.danger
    case .done, .pending: return palette.textMuted
    }
  }
}

private struct LauncherStageProgressBar: View {
  let fraction: Double?

  @Environment(\.launcherPalette) private var palette
  @Environment(\.kitChrome) private var chrome
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var pulse = false

  var body: some View {
    Capsule()
      .fill(Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.14))
      .frame(height: 5)
      .overlay(alignment: .leading) {
        GeometryReader { box in
          if let fraction {
            Capsule()
              .fill(palette.accent)
              .frame(width: box.size.width * min(max(fraction, 0), 1))
          } else {
            let barWidth = box.size.width * 0.32
            Capsule()
              .fill(palette.accent)
              .frame(width: barWidth)
              .offset(x: pulse ? box.size.width - barWidth : 0)
              .onAppear {
                guard chrome == .window, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                  pulse = true
                }
              }
              .onDisappear { pulse = false }
          }
        }
      }
      .clipShape(Capsule())
      .accessibilityElement()
      .accessibilityLabel("Progress")
      .accessibilityValue(
        fraction.map { "\(Int((min(max($0, 0), 1) * 100).rounded())) percent" } ?? "In progress"
      )
  }
}

private struct LauncherSessionView: View {
  let session: LauncherSessionBlock

  @Environment(\.launcherPalette) private var palette

  private static let heights: [CGFloat] = [
    8, 12, 16, 11, 9, 14, 18, 22, 19, 14, 10, 12, 16, 13, 10,
    13, 18, 24, 20, 15, 11, 9, 12, 15, 12, 9, 14, 19, 23, 25,
  ]

  var body: some View {
    HStack(spacing: 18) {
      Text(session.elapsedText)
        .font(.system(size: 22, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(palette.textPrimary)

      HStack(spacing: 3) {
        ForEach(Array(Self.heights.enumerated()), id: \.offset) { index, barHeight in
          Capsule()
            .fill(palette.accent.opacity(session.active ? (0.35 + Double(index) / Double(Self.heights.count) * 0.55) : 0.25))
            .frame(width: 2.5, height: barHeight)
        }
      }
      .frame(height: 26)
      .accessibilityHidden(true)
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Session elapsed \(session.elapsedText)")
  }
}

private struct LauncherInlinePillView: View {
  let pill: LauncherInlinePill
  let focus: FocusState<LauncherFocusTarget?>.Binding
  let onOpenPatchNotes: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false

  var body: some View {
    if pill.kind == .patchNotes {
      Button {
        pill.action?()
        onOpenPatchNotes()
      } label: {
        pillContent
      }
      .buttonStyle(.plain)
      .disabled(!pill.enabled)
      .onHover { hovered = $0 }
      .focused(focus, equals: .stagePatchNotes)
    } else if let action = pill.action {
      Button(action: action) {
        pillContent
      }
      .buttonStyle(.plain)
      .disabled(!pill.enabled)
      .onHover { hovered = $0 }
    } else {
      pillContent
    }
  }

  private var pillContent: some View {
    let hovered = self.hovered && pill.enabled
    return HStack(spacing: 8) {
      if let symbolName = pill.symbolName {
        Image(systemName: symbolName)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(pill.kind == .verified ? palette.textMuted : palette.textPrimary)
          .accessibilityHidden(true)
      }
      Text(pill.title)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(palette.textPrimary)
        .lineLimit(1)
        .truncationMode(.middle)
    }
    .padding(.horizontal, 16)
    .frame(height: LauncherShellMetrics.patchNotesButtonHeight)
    .background(
      Capsule().fill(
        Color(.sRGB, red: 1, green: 1, blue: 1, opacity: hovered ? 0.12 : 0.075)
      )
    )
    .overlay(
      Capsule().strokeBorder(
        Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.36 : hovered ? 0.28 : 0.16),
        lineWidth: 1
      )
    )
    .contentShape(Capsule())
    .opacity(pill.enabled ? 1 : 0.45)
  }
}

private struct LauncherActionBarView: View {
  let actions: LauncherActionBar

  var body: some View {
    HStack(spacing: LauncherShellMetrics.actionsGap) {
      LauncherPrimaryPillView(action: actions.primary)

      if let auxiliary = actions.auxiliaryIcon {
        LauncherAuxiliaryCircleButtonView(action: auxiliary)
      }

      if let secondary = actions.secondary {
        LauncherSecondaryPillButtonView(action: secondary)
      }
    }
    .frame(height: LauncherShellMetrics.actionsHeight)
  }
}

private struct LauncherPrimaryPillView: View {
  let action: LauncherPrimaryAction

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false

  var body: some View {
    switch action.kind {
    case .button(let title, let icon, let style, let enabled, let handler):
      Button(action: handler) {
        HStack(spacing: 8) {
          if let icon, icon.placement == .leading {
            Image(systemName: icon.symbolName)
              .font(.system(size: 14, weight: .semibold))
              .accessibilityHidden(true)
          }
          Text(title.uppercased())
            .font(.custom(Kit.displayFont, fixedSize: 20))
            .tracking(0.65)
            .offset(y: -Kit.displayCapsDrop(20))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
          if let icon, icon.placement == .trailing {
            Image(systemName: icon.symbolName)
              .font(.system(size: 14, weight: .semibold))
              .accessibilityHidden(true)
          }
        }
        .padding(.horizontal, 16)
        .foregroundStyle(style == .destructive ? Color.white : palette.buttonText)
        .frame(maxWidth: .infinity, minHeight: LauncherShellMetrics.actionsHeight, maxHeight: LauncherShellMetrics.actionsHeight)
        .background {
          primaryBackground(style: style, enabled: enabled)
        }
        .overlay(
          Capsule().strokeBorder(
            style == .destructive
              ? Color.white.opacity(contrast == .increased ? 0.45 : 0.25)
              : palette.buttonStroke.opacity(contrast == .increased ? 0.85 : 1),
            lineWidth: 1
          )
        )
        .brightness(hovered && enabled ? 0.04 : 0)
        .opacity(enabled ? 1 : 0.45)
        .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .disabled(!enabled)
      .onHover { hovered = $0 }
      .accessibilityLabel(title)

    case .busy(let label):
      HStack(spacing: 10) {
        LauncherSpinnerView(size: 15, color: palette.accent)
        Text(label)
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(palette.textPrimary)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
      }
      .padding(.horizontal, 18)
      .frame(maxWidth: .infinity, minHeight: LauncherShellMetrics.actionsHeight, maxHeight: LauncherShellMetrics.actionsHeight)
      .background(Capsule().fill(Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.09)))
      .overlay(
        Capsule().strokeBorder(
          Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.36 : 0.18),
          lineWidth: 1
        )
      )
      .accessibilityElement(children: .combine)
      .accessibilityLabel(label)
    }
  }

  @ViewBuilder
  private func primaryBackground(style: LauncherPrimaryAction.Style, enabled: Bool) -> some View {
    let gradient: LinearGradient = style == .destructive
      ? LinearGradient(
        colors: [palette.danger, palette.danger.opacity(0.85)],
        startPoint: .top,
        endPoint: .bottom
      )
      : LinearGradient(
        stops: [
          .init(color: palette.buttonTop, location: 0.0),
          .init(color: palette.buttonMid, location: 0.5),
          .init(color: palette.buttonBottom, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
      )

    Capsule()
      .fill(gradient)
      .shadow(
        color: enabled ? (style == .destructive ? palette.danger.opacity(0.30) : palette.buttonShadow) : .clear,
        radius: enabled ? 18 : 0,
        x: 0,
        y: enabled ? 5 : 0
      )
  }
}

private struct LauncherAuxiliaryCircleButtonView: View {
  let action: LauncherAuxiliaryIconAction

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false

  var body: some View {
    let hovered = self.hovered && action.enabled
    Button(action: action.action) {
      Image(systemName: action.symbolName)
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(palette.textPrimary)
        .frame(width: LauncherShellMetrics.actionsHeight, height: LauncherShellMetrics.actionsHeight)
        .background(
          Circle().fill(Color(.sRGB, red: 1, green: 1, blue: 1, opacity: hovered ? 0.13 : 0.08))
        )
        .overlay(
          Circle().strokeBorder(
            Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.36 : hovered ? 0.28 : 0.18),
            lineWidth: 1
          )
        )
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(!action.enabled)
    .opacity(action.enabled ? 1 : 0.45)
    .onHover { self.hovered = $0 }
    .help(action.accessibilityLabel)
    .accessibilityLabel(action.accessibilityLabel)
  }
}

private struct LauncherSecondaryPillButtonView: View {
  let action: LauncherSecondaryAction

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false

  var body: some View {
    let hovered = self.hovered && action.enabled
    Button(action: action.action) {
      Text(action.title)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(palette.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .padding(.horizontal, 14)
        .frame(minWidth: action.width, minHeight: LauncherShellMetrics.actionsHeight, maxHeight: LauncherShellMetrics.actionsHeight)
        .background(
          Capsule().fill(Color(.sRGB, red: 1, green: 1, blue: 1, opacity: hovered ? 0.13 : 0.08))
        )
        .overlay(
          Capsule().strokeBorder(
            Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.36 : hovered ? 0.28 : 0.18),
            lineWidth: 1
          )
        )
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(!action.enabled)
    .opacity(action.enabled ? 1 : 0.45)
    .onHover { self.hovered = $0 }
  }
}

private struct LauncherStageFooterView: View {
  let domain: String
  let focus: FocusState<LauncherFocusTarget?>.Binding
  let onOpenLegal: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette
  @State private var hovered = false

  var body: some View {
    HStack(spacing: 12) {
      Text(domain)
        .font(.system(size: 13, weight: .bold))
        .foregroundStyle(palette.textPrimary)

      Rectangle()
        .fill(palette.textMuted.opacity(0.35))
        .frame(width: 1, height: 13)
        .accessibilityHidden(true)

      Button(action: onOpenLegal) {
        Text("Legal info")
          .font(.system(size: 13, weight: .regular))
          .foregroundStyle(hovered ? palette.textPrimary : palette.textMuted)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { hovered = $0 }
      .focused(focus, equals: .footerLegal)
    }
  }
}

struct LauncherSpinnerView: View {
  var size: CGFloat = 15
  var color: Color

  @Environment(\.kitChrome) private var chrome
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var turning = false

  var body: some View {
    let lineWidth = max(1.5, size * 0.14)
    Circle()
      .inset(by: lineWidth / 2)
      .trim(from: 0, to: 0.75)
      .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
      .rotationEffect(.degrees(turning ? 270 : -90))
      .frame(width: size, height: size)
      .onAppear {
        guard chrome == .window, !reduceMotion else { return }
        withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
          turning = true
        }
      }
      .accessibilityHidden(true)
  }
}

struct LauncherSegment<ID: Hashable>: Identifiable {
  let id: ID
  let label: String
  var badge: String? = nil
  var disabledReason: String? = nil
}

struct LauncherSegmentedControl<ID: Hashable>: View {
  let label: String
  let options: [LauncherSegment<ID>]
  let selection: ID
  let select: @MainActor (ID) -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.isEnabled) private var enabled
  @FocusState private var focused: ID?
  @State private var hovered: ID?

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.cardRadius, style: .continuous)
    HStack(spacing: 2) {
      ForEach(options) { option in segment(option) }
    }
    .padding(LauncherShellMetrics.segmentInset)
    .background(shape.fill(Color.black.opacity(0.32)))
    .overlay(shape.strokeBorder(palette.controlBorder(increasedContrast: contrast == .increased)))
    .opacity(enabled ? 1 : 0.45)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(label)
    .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
      guard enabled, let index = options.firstIndex(where: { $0.id == (focused ?? selection) }) else {
        return .ignored
      }
      let step = press.key == .leftArrow ? -1 : 1
      var next = index + step
      while options.indices.contains(next), options[next].disabledReason != nil { next += step }
      if options.indices.contains(next) {
        focused = options[next].id
        select(options[next].id)
      }
      return .handled
    }
  }

  private func segment(_ option: LauncherSegment<ID>) -> some View {
    let selected = option.id == selection
    let available = option.disabledReason == nil
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.segmentRadius, style: .continuous)
    return Button {
      select(option.id)
    } label: {
      HStack(spacing: 5) {
        Text(option.label)
          .font(.system(size: 14, weight: selected ? .semibold : .medium))
        if let badge = option.badge, !badge.isEmpty {
          Text(badge)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Capsule().fill(palette.controlFill(increasedContrast: contrast == .increased)))
        }
      }
      .lineLimit(1)
      .foregroundStyle(selected ? palette.textPrimary : palette.textMuted)
      .frame(maxWidth: .infinity, minHeight: 32)
      .background(shape.fill(selected ? palette.toggleOn.opacity(0.5) : .clear))
      .background(shape.fill(enabled && available && hovered == option.id ? palette.controlFill(increasedContrast: false) : .clear))
      .overlay(shape.strokeBorder(selected ? palette.buttonStroke : .clear))
      .overlay(shape.strokeBorder(focused == option.id ? palette.accent : .clear, lineWidth: 2))
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .opacity(available || !enabled ? 1 : 0.45)
    .focusable(available && enabled)
    .onKeyPress(.space) {
      guard enabled && available else { return .ignored }
      select(option.id)
      return .handled
    }
    .focused($focused, equals: option.id)
    .focusEffectDisabled()
    .onHover { inside in
      if inside { hovered = option.id }
      else if hovered == option.id { hovered = nil }
    }
    .disabled(!available)
    .help(option.disabledReason ?? "")
    .accessibilityHint(option.disabledReason ?? "")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
