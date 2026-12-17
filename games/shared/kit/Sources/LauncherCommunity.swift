import SwiftUI

struct LauncherCommunityDrawerView: View {
  let profile: LauncherProfile
  let width: CGFloat
  let height: CGFloat
  let focus: FocusState<LauncherFocusTarget?>.Binding
  let onOpenURL: @MainActor (URL) -> Void
  let onClose: @MainActor () -> Void
  let onOpenLegal: @MainActor () -> Void

  private var buttonWidth: CGFloat {
    let items = (profile.discordLinks + profile.websiteLinks).map {
      LauncherButtonMeasurement(label: $0.actionLabel, extraContentWidth: 17)
    }
    return LauncherButtonWidthMeasurer.uniformWidth(
      for: items,
      minimum: 115
    )
  }

  var body: some View {
    let uniformWidth = buttonWidth
    LauncherDrawerShell(
      title: "Social",
      headerBadge: nil,
      footerCaption: "Links open in your browser",
      width: width,
      height: height,
      focus: focus,
      onClose: onClose,
      bodyContent: {
        VStack(alignment: .leading, spacing: LauncherShellMetrics.drawerSectionGap) {
          if !profile.discordLinks.isEmpty {
            VStack(alignment: .leading, spacing: LauncherShellMetrics.drawerSectionHeaderGap) {
              LauncherDrawerSectionHeader(title: "Discord")
              LauncherDrawerCard {
                ForEach(profile.discordLinks) { link in
                  LauncherSocialLinkRow(
                    link: link,
                    buttonWidth: uniformWidth,
                    onOpenURL: onOpenURL
                  )
                }
              }
            }
          }

          if !profile.websiteLinks.isEmpty {
            VStack(alignment: .leading, spacing: LauncherShellMetrics.drawerSectionHeaderGap) {
              LauncherDrawerSectionHeader(title: "Websites")
              LauncherDrawerCard {
                ForEach(profile.websiteLinks) { link in
                  LauncherSocialLinkRow(
                    link: link,
                    buttonWidth: uniformWidth,
                    onOpenURL: onOpenURL
                  )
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

private struct LauncherSocialLinkRow: View {
  let link: LauncherSocialLink
  let buttonWidth: CGFloat
  let onOpenURL: @MainActor (URL) -> Void

  @Environment(\.launcherPalette) private var palette

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: link.symbolName)
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(palette.accent)
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)

      Text(link.title)
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(palette.textPrimary)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)

      Button {
        onOpenURL(link.url)
      } label: {
        HStack(spacing: 5) {
          Text(link.actionLabel)
          Image(systemName: "arrow.up.right")
            .font(.system(size: 11, weight: .semibold))
            .accessibilityHidden(true)
        }
      }
      .buttonStyle(LauncherDrawerPillButtonStyle(width: buttonWidth))
      .accessibilityLabel("\(link.actionLabel) \(link.title)")
    }
    .padding(.horizontal, LauncherShellMetrics.cardInset)
    .padding(.vertical, 11)
    .frame(minHeight: LauncherShellMetrics.rowMinHeight)
  }
}
