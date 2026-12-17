import Foundation
import SwiftUI

struct LauncherLicenseNotice: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let title: String
  let subtitle: String
  let versionLine: String?
  let body: String

  init(
    id: String,
    title: String,
    subtitle: String,
    versionLine: String? = nil,
    body: String
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.versionLine = versionLine
    self.body = body
  }
}

struct LauncherLegalModel: Equatable, Hashable, Sendable {
  let sectionTitle: String
  let notices: [LauncherLicenseNotice]

  init(sectionTitle: String = "Quake on Mac", notices: [LauncherLicenseNotice]) {
    self.sectionTitle = sectionTitle
    self.notices = notices
  }
}

struct LauncherLicenseSpec: Equatable, Hashable, Sendable {
  let id: String
  let title: String
  let subtitle: String
  let versionLine: String?
  let filenames: [String]

  init(
    id: String,
    title: String,
    subtitle: String,
    versionLine: String? = nil,
    filenames: [String]
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.versionLine = versionLine
    self.filenames = filenames
  }
}

enum LauncherLicenseLoader {
  @MainActor
  static func loadNotices(
    specs: [LauncherLicenseSpec],
    directories: [URL]? = nil
  ) -> [LauncherLicenseNotice] {
    let searchDirs = directories ?? defaultDirectories()
    return specs.map { spec in
      let text = resolveText(filenames: spec.filenames, in: searchDirs)
        ?? "License text (\(spec.filenames.first ?? spec.id)) is not available in this build."
      return LauncherLicenseNotice(
        id: spec.id,
        title: spec.title,
        subtitle: spec.subtitle,
        versionLine: spec.versionLine,
        body: text
      )
    }
  }

  @MainActor
  static func defaultDirectories() -> [URL] {
    var dirs: [URL] = []
    if let resourceURL = Bundle.main.resourceURL {
      dirs.append(resourceURL.appendingPathComponent("Licenses"))
      dirs.append(resourceURL.appendingPathComponent("Fonts"))
    }
    dirs.append(Kit.resources.appendingPathComponent("Licenses"))
    dirs.append(Kit.resources.appendingPathComponent("Fonts"))
    return dirs
  }

  private static func resolveText(filenames: [String], in directories: [URL]) -> String? {
    for directory in directories {
      for filename in filenames {
        let candidate = directory.appendingPathComponent(filename)
        if let raw = try? String(contentsOf: candidate, encoding: .utf8) {
          let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty {
            return trimmed
          }
        }
      }
    }
    return nil
  }
}

struct LauncherLegalDrawerView: View {
  let profile: LauncherProfile
  let model: LauncherLegalModel
  @Binding var selectedLicenseID: String?
  let returnScrollID: String?
  let width: CGFloat
  let height: CGFloat
  let focus: FocusState<LauncherFocusTarget?>.Binding
  let onClose: @MainActor () -> Void
  let onOpenSettings: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette

  private var selectedNotice: LauncherLicenseNotice? {
    guard let selectedLicenseID else { return nil }
    return model.notices.first(where: { $0.id == selectedLicenseID })
  }

  var body: some View {
    LauncherDrawerShell(
      title: "Legal info",
      headerBadge: profile.footerDomain,
      footerCaption: profile.footerAttribution,
      width: width,
      height: height,
      focus: focus,
      onClose: onClose,
      bodyContent: {
        Group {
          if let notice = selectedNotice {
            LauncherLicenseReaderBody(
              notice: notice,
              focus: focus,
              onBack: { selectedLicenseID = nil }
            )
          } else {
            ScrollViewReader { proxy in
              VStack(alignment: .leading, spacing: LauncherShellMetrics.drawerSectionGap) {
                VStack(alignment: .leading, spacing: LauncherShellMetrics.drawerSectionHeaderGap) {
                  LauncherDrawerSectionHeader(title: model.sectionTitle)
                  LauncherDrawerCard {
                    VStack(alignment: .leading, spacing: 6) {
                      Text(profile.legalDisclaimerTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                      Text(profile.legalDisclaimerBody)
                        .font(.system(size: 13, weight: .regular))
                        .lineSpacing(3)
                        .foregroundStyle(palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, LauncherShellMetrics.cardInset)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                  }
                }

                if !model.notices.isEmpty {
                  VStack(alignment: .leading, spacing: LauncherShellMetrics.drawerSectionHeaderGap) {
                    LauncherDrawerSectionHeader(title: "Open source licenses")
                    LauncherDrawerCard {
                      ForEach(model.notices) { notice in
                        LauncherLegalNoticeRow(notice: notice) {
                          selectedLicenseID = notice.id
                        }
                        .focused(focus, equals: .licenseRow(notice.id))
                        .id(notice.id)
                      }
                    }
                  }
                }
              }
              .onAppear {
                if let returnScrollID {
                  proxy.scrollTo(returnScrollID, anchor: .center)
                }
              }
            }
          }
        }
        .id(selectedLicenseID ?? "legal-list")
      },
      footerTrailing: {
        LauncherDrawerFooterButton(
          title: "Settings",
          symbolName: "slider.horizontal.3",
          action: onOpenSettings
        )
      }
    )
  }
}

private struct LauncherLegalNoticeRow: View {
  let notice: LauncherLicenseNotice
  let onSelect: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette
  @State private var hovered = false

  var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Text(notice.title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(palette.textPrimary)
            .lineLimit(1)
          Text(notice.subtitle)
            .font(.system(size: 12.5, weight: .regular))
            .foregroundStyle(palette.textMuted)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Image(systemName: "chevron.right")
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(palette.accent)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, LauncherShellMetrics.cardInset)
      .padding(.vertical, 12)
      .frame(minHeight: 62)
      .background(hovered ? Color(.sRGB, red: 1, green: 1, blue: 1, opacity: 0.04) : Color.clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .accessibilityLabel("\(notice.title), \(notice.subtitle)")
  }
}

private struct LauncherLicenseReaderBody: View {
  let notice: LauncherLicenseNotice
  let focus: FocusState<LauncherFocusTarget?>.Binding
  let onBack: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette
  @State private var hoveredBack = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Button(action: onBack) {
        HStack(spacing: 6) {
          Image(systemName: "chevron.left")
            .font(.system(size: 12, weight: .semibold))
            .accessibilityHidden(true)
          Text("All notices")
            .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(hoveredBack ? palette.accent : palette.textPrimary)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { hoveredBack = $0 }
      .focused(focus, equals: .licenseBack)

      Text(notice.title)
        .font(.custom(Kit.displayFont, fixedSize: 28))
        .foregroundStyle(palette.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)

      if let versionLine = notice.versionLine, !versionLine.isEmpty {
        Text(versionLine)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(palette.accent)
      }

      Text(notice.body)
        .font(.system(size: 13.5, weight: .regular))
        .lineSpacing(4.5)
        .foregroundStyle(palette.textMuted)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
