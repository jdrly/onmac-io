import AppKit
import SwiftUI

enum LauncherDrawerKind: String, Equatable, Hashable, Sendable {
  case settings
  case social
  case legal
  case patchNotes
}

enum LauncherFocusTarget: Hashable, Sendable {
#if LAUNCHER_PREVIEW
  case topDirector
#endif
  case topSocial
  case topSettings
  case footerLegal
  case stagePatchNotes
  case drawerClose
  case licenseBack
  case licenseRow(String)
  case modalPrimary
  case modalSecondary
}

@MainActor
final class LauncherNavigationState: ObservableObject {
  @Published var activeDrawer: LauncherDrawerKind? {
    didSet { if activeDrawer != oldValue { settingsMenuID = nil } }
  }
  @Published var settingsMenuID: String?
  @Published var selectedSettingsTabID: String?
  @Published var selectedLicenseID: String?
  @Published var legalReturnScrollID: String?
#if LAUNCHER_PREVIEW
  @Published var showDirector: Bool
#endif
  @Published var lastOpener: LauncherFocusTarget?

#if LAUNCHER_PREVIEW
  init(
    activeDrawer: LauncherDrawerKind? = nil,
    selectedSettingsTabID: String? = nil,
    selectedLicenseID: String? = nil,
    showDirector: Bool = false
  ) {
    self.activeDrawer = activeDrawer
    self.selectedSettingsTabID = selectedSettingsTabID
    self.selectedLicenseID = selectedLicenseID
    self.legalReturnScrollID = selectedLicenseID
    self.showDirector = showDirector
  }
#else
  init(
    activeDrawer: LauncherDrawerKind? = nil,
    selectedSettingsTabID: String? = nil,
    selectedLicenseID: String? = nil
  ) {
    self.activeDrawer = activeDrawer
    self.selectedSettingsTabID = selectedSettingsTabID
    self.selectedLicenseID = selectedLicenseID
    self.legalReturnScrollID = selectedLicenseID
  }
#endif

  func openDrawer(_ kind: LauncherDrawerKind, from opener: LauncherFocusTarget? = nil) {
    if let opener {
      lastOpener = opener
    }
    if kind != .legal {
      selectedLicenseID = nil
    }
#if LAUNCHER_PREVIEW
    showDirector = false
#endif
    activeDrawer = kind
  }

  func openSettings(tabID: String? = nil, from opener: LauncherFocusTarget? = nil) {
    if let tabID {
      selectedSettingsTabID = tabID
    }
    openDrawer(.settings, from: opener)
  }

  func toggleDrawer(_ kind: LauncherDrawerKind, from opener: LauncherFocusTarget) {
    if activeDrawer == kind {
      _ = closeDrawer()
    } else {
      openDrawer(kind, from: opener)
    }
  }

  func openLicense(_ id: String) {
    legalReturnScrollID = id
    selectedLicenseID = id
  }

  @discardableResult
  func closeLicense() -> LauncherFocusTarget {
    let previousID = selectedLicenseID ?? legalReturnScrollID
    selectedLicenseID = nil
    if let previousID {
      return .licenseRow(previousID)
    }
    return .drawerClose
  }

  @discardableResult
  func closeDrawer() -> LauncherFocusTarget? {
    activeDrawer = nil
    selectedLicenseID = nil
    let opener = lastOpener
    lastOpener = nil
    return opener
  }

#if LAUNCHER_PREVIEW
  func toggleDirector() {
    if showDirector {
      showDirector = false
    } else {
      activeDrawer = nil
      selectedLicenseID = nil
      lastOpener = .topDirector
      showDirector = true
    }
  }
#endif

  @discardableResult
  func dismissForemostLayer(hasModal: Bool, dismissModal: () -> Void) -> LauncherFocusTarget? {
    if hasModal {
      dismissModal()
      return activeDrawer != nil ? .drawerClose : lastOpener
    }
#if LAUNCHER_PREVIEW
    if showDirector {
      showDirector = false
      return .topDirector
    }
#endif
    if settingsMenuID != nil {
      settingsMenuID = nil
      return nil
    }
    if activeDrawer == .legal, selectedLicenseID != nil {
      return closeLicense()
    }
    if activeDrawer != nil {
      return closeDrawer()
    }
    return nil
  }
}

enum LauncherTone: Equatable, Hashable, Sendable {
  case accent
  case good
  case warning
  case danger
  case muted

  func color(in palette: LauncherPalette) -> Color {
    switch self {
    case .accent: return palette.accent
    case .good: return palette.good
    case .warning: return palette.warning
    case .danger: return palette.danger
    case .muted: return palette.textMuted
    }
  }
}

struct LauncherNotice: Equatable, Sendable {
  let id: String
  let message: String
  let symbolName: String
  let tone: LauncherTone

  init(
    id: String = "notice",
    message: String,
    symbolName: String = "checkmark.circle",
    tone: LauncherTone = .accent
  ) {
    self.id = id
    self.message = message
    self.symbolName = symbolName
    self.tone = tone
  }
}

struct LauncherModalButton {
  enum Role: Equatable, Sendable {
    case primary
    case secondary
    case destructive
  }

  let title: String
  let role: Role
  let enabled: Bool
  let action: @MainActor () -> Void

  init(
    title: String,
    role: Role = .primary,
    enabled: Bool = true,
    action: @escaping @MainActor () -> Void
  ) {
    self.title = title
    self.role = role
    self.enabled = enabled
    self.action = action
  }
}

struct LauncherModal {
  enum Body: Equatable, Sendable {
    case message(String)
    case log([String])
  }

  let id: String
  let title: String
  let body: Body
  let primaryAction: LauncherModalButton
  let secondaryAction: LauncherModalButton?
  let onDismiss: @MainActor () -> Void

  init(
    id: String = "modal",
    title: String,
    body: Body,
    primaryAction: LauncherModalButton,
    secondaryAction: LauncherModalButton? = nil,
    onDismiss: @escaping @MainActor () -> Void
  ) {
    self.id = id
    self.title = title
    self.body = body
    self.primaryAction = primaryAction
    self.secondaryAction = secondaryAction
    self.onDismiss = onDismiss
  }
}

#if LAUNCHER_PREVIEW
struct LauncherDirectorPreset: Identifiable {
  let id: String
  let title: String
  let selected: Bool
  let select: @MainActor () -> Void
}

struct LauncherDirectorQuickAction: Identifiable {
  let id: String
  let title: String
  let active: Bool
  let trigger: @MainActor () -> Void
}

struct LauncherDirectorConfig {
  let title: String
  let subtitle: String
  let presets: [LauncherDirectorPreset]
  let quickActions: [LauncherDirectorQuickAction]

  init(
    title: String = "Prototype Director",
    subtitle: String = "Interactive prototype",
    presets: [LauncherDirectorPreset],
    quickActions: [LauncherDirectorQuickAction] = []
  ) {
    self.title = title
    self.subtitle = subtitle
    self.presets = presets
    self.quickActions = quickActions
  }
}
#endif

struct LauncherSnapshot {
  let stage: LauncherStageState
  let actions: LauncherActionBar
  let settings: LauncherSettingsModel
  let legal: LauncherLegalModel
  let releases: LauncherReleasesModel
  let modal: LauncherModal?
  let notice: LauncherNotice?
  let onOpenURL: (@MainActor (URL) -> Void)?

  init(
    stage: LauncherStageState,
    actions: LauncherActionBar,
    settings: LauncherSettingsModel,
    legal: LauncherLegalModel,
    releases: LauncherReleasesModel,
    modal: LauncherModal? = nil,
    notice: LauncherNotice? = nil,
    onOpenURL: (@MainActor (URL) -> Void)? = nil
  ) {
    self.stage = stage
    self.actions = actions
    self.settings = settings
    self.legal = legal
    self.releases = releases
    self.modal = modal
    self.notice = notice
    self.onOpenURL = onOpenURL
  }
}

extension View {
  func launcherWindow() -> some View {
    let visible = NSScreen.main?.visibleFrame.size
    let width = LauncherShellMetrics.referenceWidth
    let height = LauncherShellMetrics.referenceHeight
    return frame(width: min(width, visible?.width ?? width), height: min(height, visible?.height ?? height))
      .underTitleBar()
  }
}

struct LauncherShellView: View {
  let profile: LauncherProfile
  let snapshot: LauncherSnapshot
  @ObservedObject var navigation: LauncherNavigationState
#if LAUNCHER_PREVIEW
  var director: LauncherDirectorConfig? = nil
#endif

  @Environment(\.kitChrome) private var chrome
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @FocusState private var focusedTarget: LauncherFocusTarget?

  private var directorOverlayActive: Bool {
#if LAUNCHER_PREVIEW
    director != nil && navigation.showDirector
#else
    false
#endif
  }

  private var hasDismissibleLayer: Bool {
    stageBlocked || navigation.settingsMenuID != nil
  }

  private var stageBlocked: Bool {
    navigation.activeDrawer != nil || snapshot.modal != nil || directorOverlayActive
  }

  private var openURLAction: @MainActor (URL) -> Void {
    snapshot.onOpenURL ?? { url in
      _ = NSWorkspace.shared.open(url)
    }
  }

  var body: some View {
    GeometryReader { box in
      let width = max(box.size.width, LauncherShellMetrics.minimumWidth)
      let height = max(box.size.height, LauncherShellMetrics.minimumHeight)
      let actionY = max(240, height - (LauncherShellMetrics.referenceHeight - LauncherShellMetrics.actionsY))
      let footerY = height - (LauncherShellMetrics.referenceHeight - LauncherShellMetrics.footerY)
      let stageX = min(LauncherShellMetrics.stageX, max(28, width * 0.055))
      let stageWidth = min(LauncherShellMetrics.stageWidth, max(280, width - stageX * 2))
      let drawerWidth = min(LauncherShellMetrics.drawerWidth, max(360, width - LauncherShellMetrics.drawerY * 2))
      let drawerHeight = max(420, height - LauncherShellMetrics.drawerY * 2)
      let drawerX = max(LauncherShellMetrics.drawerY, width - drawerWidth - LauncherShellMetrics.drawerY)

      ZStack(alignment: .topLeading) {
        LauncherBackdropView(
          profile: profile,
          canvasSize: CGSize(width: width, height: height)
        )

        if chrome == .picture {
          TrafficLights().offset(x: TrafficLights.inset, y: TrafficLights.inset)
        }

        if let notice = snapshot.notice {
          LauncherNoticePill(notice: notice)
            .frame(maxWidth: max(220, drawerX - 134), alignment: .leading)
            .offset(x: 110, y: LauncherShellMetrics.topUtilityY)
            .zIndex(2)
        }

        LauncherStageColumnView(
          profile: profile,
          stage: snapshot.stage,
          actions: snapshot.actions,
          stageWidth: stageWidth,
          actionY: actionY,
          footerY: footerY,
          focus: $focusedTarget,
          onOpenLegal: {
            navigation.openDrawer(.legal, from: .footerLegal)
          },
          onOpenPatchNotes: {
            navigation.openDrawer(.patchNotes, from: .stagePatchNotes)
          }
        )
        .offset(x: stageX, y: 0)
        .allowsHitTesting(!stageBlocked)
        .disabled(stageBlocked)

        topUtilityBar
          .padding(.top, LauncherShellMetrics.topUtilityY)
          .padding(.trailing, LauncherShellMetrics.topUtilityRightInset)
          .frame(width: width, alignment: .topTrailing)
          .allowsHitTesting(snapshot.modal == nil)
          .disabled(snapshot.modal != nil)
          .zIndex(3)

        if let activeDrawer = navigation.activeDrawer {
          Button {
            if let restored = navigation.closeDrawer() {
              focusedTarget = restored
            }
          } label: {
            Color(rgba: reduceTransparency ? 0x00000066 : 0x00000035)
              .frame(width: width, height: height)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Dismiss panel")
          .transition(.opacity)
          .zIndex(4)

          ZStack {
            drawerView(for: activeDrawer, width: drawerWidth, height: drawerHeight)
              .disabled(snapshot.modal != nil)
              .id(activeDrawer)
              .transition(.opacity)
          }
          .offset(x: drawerX, y: LauncherShellMetrics.drawerY)
          .transition(reduceMotion ? .identity : .move(edge: .trailing).combined(with: .opacity))
          .zIndex(5)
        }

#if LAUNCHER_PREVIEW
        if let director, navigation.showDirector {
          Color(rgba: 0x00000048)
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture {
              navigation.showDirector = false
              focusedTarget = .topDirector
            }
            .zIndex(6)

          LauncherDirectorOverlayView(
            config: director,
            maxWidth: min(952, width - 148),
            onClose: {
              navigation.showDirector = false
              focusedTarget = .topDirector
            }
          )
          .frame(width: width, alignment: .top)
          .padding(.top, 24)
          .zIndex(7)
        }
#endif

        if let modal = snapshot.modal {
          Color(rgba: reduceTransparency ? 0x0000008A : 0x00000059)
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture {
              modal.onDismiss()
              if let restored = navigation.activeDrawer != nil ? LauncherFocusTarget.drawerClose : navigation.lastOpener {
                focusedTarget = restored
              }
            }
            .zIndex(8)

          LauncherModalDialogView(modal: modal, focus: $focusedTarget)
            .frame(width: width, height: height, alignment: .center)
            .zIndex(9)
        }

        if hasDismissibleLayer {
          Button("") {
            let restored = navigation.dismissForemostLayer(
              hasModal: snapshot.modal != nil,
              dismissModal: { snapshot.modal?.onDismiss() }
            )
            if let restored {
              focusedTarget = restored
            }
          }
          .keyboardShortcut(.cancelAction)
          .frame(width: 0, height: 0)
          .opacity(0)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
      }
      .frame(width: width, height: height, alignment: .topLeading)
      .overlayPreferenceValue(LauncherMenuAnchor.self) { menu in
        if let menu, navigation.settingsMenuID == menu.id, snapshot.modal == nil {
          GeometryReader { proxy in
            Button {
              navigation.settingsMenuID = nil
            } label: {
              Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss menu")
            LauncherSettingsMenuPanel(menu: menu, trigger: proxy[menu.bounds], height: proxy.size.height)
          }
        }
      }
      .clipped()
    }
    .environmentObject(navigation)
    .frame(
      minWidth: LauncherShellMetrics.minimumWidth,
      idealWidth: LauncherShellMetrics.referenceWidth,
      minHeight: LauncherShellMetrics.minimumHeight,
      idealHeight: LauncherShellMetrics.referenceHeight
    )
    .background(profile.palette.base)
    .foregroundStyle(profile.palette.textPrimary)
    .environment(\.launcherPalette, profile.palette)
    .preferredColorScheme(.dark)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: navigation.activeDrawer)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: snapshot.modal?.id)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: snapshot.notice?.id)
    .onChange(of: navigation.activeDrawer) { _, newValue in
      if newValue != nil {
        focusedTarget = .drawerClose
      }
    }
    .onChange(of: navigation.selectedLicenseID) { _, newValue in
      if newValue != nil {
        focusedTarget = .licenseBack
      }
    }
    .onChange(of: snapshot.modal?.id) { _, newValue in
      if newValue != nil {
        navigation.settingsMenuID = nil
        focusedTarget = .modalPrimary
      }
    }
  }

  @ViewBuilder
  private var topUtilityBar: some View {
#if LAUNCHER_PREVIEW
    LauncherTopUtilityBar(
      hasDirector: director != nil,
      activeDrawer: navigation.activeDrawer,
      directorOpen: directorOverlayActive,
      focus: $focusedTarget,
      onDirector: {
        navigation.toggleDirector()
      },
      onSocial: {
        navigation.toggleDrawer(.social, from: .topSocial)
      },
      onSettings: {
        navigation.toggleDrawer(.settings, from: .topSettings)
      }
    )
#else
    LauncherTopUtilityBar(
      activeDrawer: navigation.activeDrawer,
      focus: $focusedTarget,
      onSocial: {
        navigation.toggleDrawer(.social, from: .topSocial)
      },
      onSettings: {
        navigation.toggleDrawer(.settings, from: .topSettings)
      }
    )
#endif
  }

  @ViewBuilder
  private func drawerView(for kind: LauncherDrawerKind, width: CGFloat, height: CGFloat) -> some View {
    let closeAction: @MainActor () -> Void = {
      if let restored = navigation.closeDrawer() {
        focusedTarget = restored
      }
    }
    switch kind {
    case .settings:
      LauncherSettingsDrawerView(
        model: snapshot.settings,
        selectedTabID: Binding(
          get: { navigation.selectedSettingsTabID ?? snapshot.settings.tabs.first?.id ?? "" },
          set: { navigation.selectedSettingsTabID = $0 }
        ),
        width: width,
        height: height,
        focus: $focusedTarget,
        onClose: closeAction,
        onOpenLegal: {
          navigation.openDrawer(.legal)
        }
      )
    case .social:
      LauncherCommunityDrawerView(
        profile: profile,
        width: width,
        height: height,
        focus: $focusedTarget,
        onOpenURL: openURLAction,
        onClose: closeAction,
        onOpenLegal: {
          navigation.openDrawer(.legal)
        }
      )
    case .legal:
      LauncherLegalDrawerView(
        profile: profile,
        model: snapshot.legal,
        selectedLicenseID: Binding(
          get: { navigation.selectedLicenseID },
          set: { newValue in
            if let newValue {
              navigation.openLicense(newValue)
            } else {
              focusedTarget = navigation.closeLicense()
            }
          }
        ),
        returnScrollID: navigation.legalReturnScrollID,
        width: width,
        height: height,
        focus: $focusedTarget,
        onClose: closeAction,
        onOpenSettings: {
          navigation.openDrawer(.settings)
        }
      )
    case .patchNotes:
      LauncherReleasesDrawerView(
        profile: profile,
        model: snapshot.releases,
        width: width,
        height: height,
        focus: $focusedTarget,
        onOpenURL: openURLAction,
        onClose: closeAction
      )
      .id(snapshot.releases.state == .idle
        ? [profile.repository, profile.releasePrefix, snapshot.releases.offeredVersion, snapshot.releases.installedVersion]
        : [] as [String?])
    }
  }
}

private struct LauncherBackdropView: View {
  let profile: LauncherProfile
  let canvasSize: CGSize

  var body: some View {
    let scale = max(
      canvasSize.width / LauncherShellMetrics.referenceWidth,
      canvasSize.height / LauncherShellMetrics.referenceHeight
    )
    let artRect = profile.artwork.backgroundRect
    let scaledWidth = artRect.width * scale
    let scaledHeight = artRect.height * scale
    let scaledX = artRect.minX * scale
    let scaledY = artRect.minY * scale

    ZStack(alignment: .topLeading) {
      profile.palette.base

      if let image = Kit.art(profile.artwork.backgroundResource) {
        Image(nsImage: image)
          .resizable()
          .interpolation(.high)
          .frame(width: scaledWidth, height: scaledHeight)
          .offset(x: scaledX, y: scaledY)
      }

      LinearGradient(
        stops: profile.palette.horizontalOverlayStops,
        startPoint: .leading,
        endPoint: .trailing
      )

      LinearGradient(
        stops: profile.palette.verticalOverlayStops,
        startPoint: .top,
        endPoint: .bottom
      )
    }
    .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
    .clipped()
    .accessibilityHidden(true)
  }
}

private struct LauncherTopUtilityBar: View {
#if LAUNCHER_PREVIEW
  let hasDirector: Bool
#endif
  let activeDrawer: LauncherDrawerKind?
#if LAUNCHER_PREVIEW
  let directorOpen: Bool
#endif
  let focus: FocusState<LauncherFocusTarget?>.Binding
#if LAUNCHER_PREVIEW
  let onDirector: @MainActor () -> Void
#endif
  let onSocial: @MainActor () -> Void
  let onSettings: @MainActor () -> Void

  var body: some View {
    HStack(spacing: LauncherShellMetrics.topUtilityGap) {
#if LAUNCHER_PREVIEW
      if hasDirector {
        LauncherUtilityCircleButton(
          symbolName: "film",
          accessibilityLabel: "Prototype Director",
          active: directorOpen,
          action: onDirector
        )
        .focused(focus, equals: .topDirector)
      }
#endif

      LauncherUtilityCircleButton(
        symbolName: "person.2",
        accessibilityLabel: "Social",
        active: activeDrawer == .social,
        action: onSocial
      )
      .focused(focus, equals: .topSocial)

      LauncherUtilityCircleButton(
        symbolName: "slider.horizontal.3",
        accessibilityLabel: "Settings",
        active: activeDrawer == .settings,
        action: onSettings
      )
      .focused(focus, equals: .topSettings)
    }
  }
}

private struct LauncherUtilityCircleButton: View {
  let symbolName: String
  let accessibilityLabel: String
  let active: Bool
  let action: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var hovered = false

  var body: some View {
    Button(action: action) {
      Image(systemName: symbolName)
        .font(.system(size: 16, weight: .medium))
        .foregroundStyle(active ? palette.accent : palette.textPrimary)
        .frame(width: LauncherShellMetrics.topUtilitySize, height: LauncherShellMetrics.topUtilitySize)
        .background(
          Circle().fill(
            active
              ? palette.accent.opacity(0.20)
              : Color(rgba: hovered ? 0x1E1916CC : 0x161210B3)
          )
        )
        .overlay(
          Circle().strokeBorder(
            active
              ? palette.accent.opacity(0.65)
              : Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.36 : hovered ? 0.26 : 0.16),
            lineWidth: 1
          )
        )
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .help(accessibilityLabel)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityAddTraits(active ? .isSelected : [])
  }
}

private struct LauncherNoticePill: View {
  let notice: LauncherNotice

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: notice.symbolName)
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(notice.tone.color(in: palette))
        .accessibilityHidden(true)
      Text(notice.message)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(palette.textPrimary)
        .lineLimit(1)
    }
    .padding(.horizontal, 18)
    .frame(minWidth: 260, minHeight: 40, maxHeight: 40)
    .background(Capsule().fill(Color(rgba: 0x1B1613E0)))
    .overlay(
      Capsule().strokeBorder(
        Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.34 : 0.14),
        lineWidth: 1
      )
    )
    .accessibilityElement(children: .combine)
    .accessibilityLabel(notice.message)
  }
}

private struct LauncherModalDialogView: View {
  let modal: LauncherModal
  let focus: FocusState<LauncherFocusTarget?>.Binding

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var width: CGFloat {
    switch modal.body {
    case .message: 352
    case .log: 520
    }
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.drawerRadius, style: .continuous)
    VStack(alignment: .leading, spacing: 14) {
      Text(modal.title)
        .font(.system(size: 17, weight: .bold))
        .foregroundStyle(palette.textPrimary)
        .fixedSize(horizontal: false, vertical: true)

      switch modal.body {
      case .message(let text):
        Text(text)
          .font(.system(size: 13.5, weight: .regular))
          .lineSpacing(3)
          .foregroundStyle(palette.textMuted)
          .fixedSize(horizontal: false, vertical: true)
      case .log(let lines):
        ScrollView {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
              Text(verbatim: line)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(palette.textMuted)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
        .frame(maxHeight: 280)
      }

      HStack(spacing: 10) {
        if case .log(let lines) = modal.body {
          modalButton(LauncherModalButton(title: "Copy log", role: .secondary) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
          })
        }
        Spacer(minLength: 0)
        if let secondary = modal.secondaryAction {
          modalButton(secondary)
            .focused(focus, equals: .modalSecondary)
        }
        modalButton(modal.primaryAction)
          .focused(focus, equals: .modalPrimary)
      }
      .padding(.top, 4)
    }
    .padding(22)
    .frame(width: width, alignment: .leading)
    .background(shape.fill(palette.drawerTop(reduceTransparency: reduceTransparency)))
    .overlay(
      shape.strokeBorder(
        Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.36 : 0.16),
        lineWidth: 1
      )
    )
    .shadow(color: Color(rgba: 0x00000080), radius: 24, x: 0, y: 12)
  }

  @ViewBuilder
  private func modalButton(_ spec: LauncherModalButton) -> some View {
    Button(action: spec.action) {
      Text(spec.title)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(foreground(for: spec.role))
        .padding(.horizontal, 16)
        .frame(height: 32)
        .background(background(for: spec.role))
        .overlay(
          Capsule().strokeBorder(border(for: spec.role), lineWidth: 1)
        )
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .disabled(!spec.enabled)
    .opacity(spec.enabled ? 1 : 0.45)
  }

  private func foreground(for role: LauncherModalButton.Role) -> Color {
    switch role {
    case .primary: return palette.buttonText
    case .secondary: return palette.textPrimary
    case .destructive: return Color.white
    }
  }

  @ViewBuilder
  private func background(for role: LauncherModalButton.Role) -> some View {
    switch role {
    case .primary:
      Capsule().fill(
        LinearGradient(
          colors: [palette.buttonTop, palette.buttonMid, palette.buttonBottom],
          startPoint: .top,
          endPoint: .bottom
        )
      )
    case .secondary:
      Capsule().fill(palette.controlFill(increasedContrast: contrast == .increased))
    case .destructive:
      Capsule().fill(palette.danger)
    }
  }

  private func border(for role: LauncherModalButton.Role) -> Color {
    switch role {
    case .primary: return palette.buttonStroke.opacity(0.65)
    case .secondary: return palette.controlBorder(increasedContrast: contrast == .increased)
    case .destructive: return Color.white.opacity(0.24)
    }
  }
}

#if LAUNCHER_PREVIEW
private struct LauncherDirectorOverlayView: View {
  let config: LauncherDirectorConfig
  let maxWidth: CGFloat
  let onClose: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast

  private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 7)

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: LauncherShellMetrics.drawerRadius, style: .continuous)
    let chip = RoundedRectangle(cornerRadius: LauncherShellMetrics.controlRadius, style: .continuous)
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        Image(systemName: "film")
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(palette.textPrimary)
          .accessibilityHidden(true)
        Text(config.title)
          .font(.system(size: 14, weight: .bold))
          .foregroundStyle(palette.textPrimary)
        Text(config.subtitle)
          .font(.system(size: 13, weight: .regular))
          .foregroundStyle(palette.textMuted)
        Spacer(minLength: 0)
        ForEach(config.quickActions) { quick in
          Button(action: quick.trigger) {
            Text(quick.title)
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(quick.active ? palette.buttonText : palette.textPrimary)
              .padding(.horizontal, 14)
              .frame(height: 28)
              .background(
                Capsule().fill(
                  quick.active
                    ? palette.buttonMid
                    : palette.controlFill(increasedContrast: contrast == .increased)
                )
              )
              .overlay(
                Capsule().strokeBorder(palette.controlBorder(increasedContrast: contrast == .increased), lineWidth: 1)
              )
          }
          .buttonStyle(.plain)
        }
        Button(action: onClose) {
          Image(systemName: "xmark")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(palette.textPrimary)
            .frame(width: 28, height: 28)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close Prototype Director")
      }

      LazyVGrid(columns: columns, spacing: 8) {
        ForEach(config.presets) { preset in
          Button(action: preset.select) {
            Text(preset.title)
              .font(.system(size: 12, weight: .semibold))
              .foregroundStyle(preset.selected ? palette.buttonText : palette.textPrimary)
              .lineLimit(1)
              .minimumScaleFactor(0.85)
              .frame(maxWidth: .infinity)
              .frame(height: 30)
              .background(
                chip.fill(
                  preset.selected
                    ? palette.buttonMid
                    : Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.08)
                )
              )
              .contentShape(chip)
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(preset.selected ? .isSelected : [])
        }
      }
    }
    .padding(18)
    .frame(width: maxWidth, alignment: .leading)
    .background(shape.fill(Color(rgba: 0x1D1714F2)))
    .overlay(
      shape.strokeBorder(
        Color(.sRGB, red: 1, green: 1, blue: 1, opacity: contrast == .increased ? 0.34 : 0.14),
        lineWidth: 1
      )
    )
    .shadow(color: Color(rgba: 0x00000080), radius: 24, x: 0, y: 12)
  }
}
#endif
