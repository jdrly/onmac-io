import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

enum LauncherReleaseBadge: Equatable, Hashable, Sendable {
  case available
  case installed
  case custom(String)

  var title: String {
    switch self {
    case .available: return "AVAILABLE"
    case .installed: return "INSTALLED"
    case .custom(let label): return label.uppercased()
    }
  }

  var isAccent: Bool {
    if case .available = self { return true }
    return false
  }
}

struct LauncherReleaseNoteBlock: Identifiable, Equatable, Hashable, Sendable {
  enum Kind: Equatable, Hashable, Sendable {
    case heading(String)
    case bullet(String)
    case paragraph(String)
  }

  let id: Int
  let kind: Kind
}

struct LauncherReleaseEntry: Identifiable, Equatable, Hashable, Sendable {
  let id: String
  let tagName: String
  let version: String
  let title: String
  let badge: LauncherReleaseBadge?
  let publishedAt: Date?
  let url: URL
  let blocks: [LauncherReleaseNoteBlock]

  init(
    id: String,
    tagName: String,
    version: String,
    title: String,
    badge: LauncherReleaseBadge? = nil,
    publishedAt: Date? = nil,
    url: URL,
    blocks: [LauncherReleaseNoteBlock]
  ) {
    self.id = id
    self.tagName = tagName
    self.version = version
    self.title = title
    self.badge = badge
    self.publishedAt = publishedAt
    self.url = url
    self.blocks = blocks
  }
}

enum LauncherReleaseMarkdownParser {
  static func parse(_ markdown: String) -> [LauncherReleaseNoteBlock] {
    var blocks: [LauncherReleaseNoteBlock] = []
    var textLines: [String] = []
    var inBullet = false

    func append(_ kind: LauncherReleaseNoteBlock.Kind) {
      blocks.append(LauncherReleaseNoteBlock(id: blocks.count, kind: kind))
    }

    func flushText() {
      let text = cleanInline(textLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines))
      if !text.isEmpty { append(inBullet ? .bullet(text) : .paragraph(text)) }
      textLines.removeAll()
      inBullet = false
    }

    for rawLine in markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.isEmpty {
        flushText()
        continue
      }
      let heading = line.drop(while: { $0 == "#" })
      if heading.count < line.count, heading.first?.isWhitespace ?? true {
        flushText()
        let text = heading.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { append(.heading(cleanInline(text))) }
        continue
      }
      if let bulletText = stripBulletPrefix(line) {
        flushText()
        inBullet = true
        textLines.append(bulletText)
        continue
      }
      textLines.append(line)
    }
    flushText()
    return blocks
  }

  private static func stripBulletPrefix(_ line: String) -> String? {
    for prefix in ["- ", "* ", "+ ", "\u{2022} "] {
      if line.hasPrefix(prefix) {
        return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
      }
    }
    return nil
  }

  private static func cleanInline(_ text: String) -> String {
    var result = text
    result = result.replacingOccurrences(of: "**", with: "")
    result = result.replacingOccurrences(of: "__", with: "")
    result = result.replacingOccurrences(of: "`", with: "")
    return result
  }
}

enum LauncherReleasesState: Equatable, Sendable {
  case idle
  case loading(cached: [LauncherReleaseEntry] = [])
  case loaded(entries: [LauncherReleaseEntry], stale: Bool = false)
  case empty
  case failed(message: String, cached: [LauncherReleaseEntry] = [])

  var entries: [LauncherReleaseEntry] {
    switch self {
    case .loaded(let entries, _), .failed(_, let entries), .loading(let entries): return entries
    case .idle, .empty: return []
    }
  }
}

struct LauncherReleasesModel {
  let state: LauncherReleasesState
  let installedVersion: String?
  let offeredVersion: String?
  let githubURL: URL
  let onRetry: (@MainActor () -> Void)?

  static func github(profile: LauncherProfile, offeredVersion: String?) -> Self {
    Self(
      state: .idle,
      installedVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
      offeredVersion: offeredVersion,
      githubURL: profile.releasesFallbackURL
    )
  }

  func link(for state: LauncherReleasesState) -> URL {
    guard let version = offeredVersion ?? installedVersion else { return githubURL }
    return state.entries.first { $0.version == version }?.url ?? githubURL
  }

  static func isPreview(_ version: String) -> Bool {
    version.contains("-dev.") || version.contains("-rc.")
  }

  func missingVersions(in entries: [LauncherReleaseEntry]) -> [String] {
    let installed = installedVersion.flatMap { version in
      version == offeredVersion || Self.isPreview(version) ? nil : version
    }
    return [offeredVersion, installed].compactMap { $0 }.filter { version in
      !entries.contains { $0.version == version }
    }
  }

  init(
    state: LauncherReleasesState,
    installedVersion: String? = nil,
    offeredVersion: String? = nil,
    githubURL: URL,
    onRetry: (@MainActor () -> Void)? = nil
  ) {
    self.state = state
    func version(_ raw: String?) -> String? {
      guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
      return value
    }
    self.installedVersion = version(installedVersion)
    self.offeredVersion = version(offeredVersion)
    self.githubURL = githubURL
    self.onRetry = onRetry
  }
}

#if canImport(SwiftUI)
struct LauncherReleasesDrawerView: View {
  let profile: LauncherProfile
  let model: LauncherReleasesModel
  let width: CGFloat
  let height: CGFloat
  let focus: FocusState<LauncherFocusTarget?>.Binding
  let onOpenURL: @MainActor (URL) -> Void
  let onClose: @MainActor () -> Void

  @Environment(\.launcherPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast

  @State private var response: LauncherReleasesState = .loading()
  @State private var attempt = 0

  private var state: LauncherReleasesState {
    model.state == .idle ? response : model.state
  }

  private var retry: (@MainActor () -> Void)? {
    guard model.state == .idle else { return model.onRetry }
    return { attempt += 1 }
  }

  private var footerCaption: String? {
    guard let installed = model.installedVersion, !installed.isEmpty else { return nil }
    return "Installed version \(installed)"
  }

  var body: some View {
    LauncherDrawerShell(
      title: "Patch notes",
      headerBadge: profile.displayName,
      footerCaption: footerCaption,
      width: width,
      height: height,
      focus: focus,
      onClose: onClose,
      bodyContent: {
        VStack(alignment: .leading, spacing: 20) {
          switch state {
          case .idle:
            loadingBanner("Loading release notes...")

          case .loading(let cached):
            loadingBanner(cached.isEmpty ? "Loading release notes..." : "Refreshing release notes...")
            if !cached.isEmpty {
              releasesList(cached)
            }

          case .loaded(let entries, let stale):
            if stale {
              statusBanner(
                symbolName: "clock.arrow.circlepath",
                tone: .warning,
                text: "Showing cached release notes.",
                retry: retry
              )
            }
            if entries.isEmpty {
              emptyState
            } else {
              let missing = model.missingVersions(in: entries)
              if !missing.isEmpty {
                statusBanner(
                  symbolName: "doc.text.magnifyingglass", tone: .warning,
                  text: "No release found for " + missing.joined(separator: ", ") + ".", retry: retry
                )
              }
              releasesList(entries)
            }

          case .empty:
            emptyState

          case .failed(let message, let cached):
            statusBanner(
              symbolName: "exclamationmark.triangle",
              tone: .danger,
              text: message,
              retry: retry
            )
            if !cached.isEmpty {
              releasesList(cached)
            }
          }
        }
      },
      footerTrailing: {
        LauncherDrawerFooterButton(
          title: "View on GitHub",
          symbolName: "arrow.up.right",
          action: { onOpenURL(model.link(for: state)) }
        )
      }
    )
    .task(id: attempt) {
      guard model.state == .idle else { return }
      response = .loading(cached: response.entries)
      if let result = await LauncherReleaseClient.shared.load(
        profile: profile, offered: model.offeredVersion, installed: model.installedVersion
      ), !Task.isCancelled {
        response = result
      }
    }
  }

  private func loadingBanner(_ message: String) -> some View {
    HStack(spacing: 10) {
      LauncherSpinnerView(size: 14, color: palette.accent)
      Text(message)
        .font(.system(size: 13.5, weight: .medium))
        .foregroundStyle(palette.textMuted)
    }
    .padding(.vertical, 8)
  }

  private var emptyState: some View {
    LauncherDrawerCard {
      VStack(alignment: .leading, spacing: 12) {
        Text("No release notes available for \(profile.displayName) yet.")
          .font(.system(size: 13.5, weight: .regular))
          .foregroundStyle(palette.textMuted)
          .fixedSize(horizontal: false, vertical: true)
        if let onRetry = retry {
          Button("Try again", action: onRetry)
            .buttonStyle(LauncherDrawerPillButtonStyle())
        }
      }
      .padding(LauncherShellMetrics.cardInset)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func statusBanner(
    symbolName: String,
    tone: LauncherTone,
    text: String,
    retry: (@MainActor () -> Void)?
  ) -> some View {
    LauncherDrawerCard {
      HStack(alignment: .center, spacing: 12) {
        Image(systemName: symbolName)
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(tone.color(in: palette))
          .accessibilityHidden(true)
        Text(text)
          .font(.system(size: 13, weight: .regular))
          .lineSpacing(2)
          .foregroundStyle(palette.textPrimary)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
        if let retry {
          Button("Try again", action: retry)
            .buttonStyle(LauncherDrawerPillButtonStyle())
        }
      }
      .padding(LauncherShellMetrics.cardInset)
    }
  }

  private func releasesList(_ entries: [LauncherReleaseEntry]) -> some View {
    VStack(alignment: .leading, spacing: 20) {
      ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
        if index > 0 {
          Rectangle()
            .fill(palette.hairline(increasedContrast: contrast == .increased))
            .frame(height: 1)
        }
        LauncherReleaseEntryView(entry: entry)
      }
    }
  }
}

private struct LauncherReleaseEntryView: View {
  let entry: LauncherReleaseEntry

  @Environment(\.launcherPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(entry.title)
          .font(.custom(Kit.displayFont, fixedSize: 24))
          .foregroundStyle(palette.textPrimary)
          .accessibilityAddTraits(.isHeader)

        if let badge = entry.badge {
          Text(badge.title)
            .font(.custom(Kit.displayFont, fixedSize: 13))
            .tracking(1.1)
            .foregroundStyle(badge.isAccent ? palette.accent : palette.textMuted)
        }
      }

      if entry.blocks.isEmpty {
        Text("No details provided for this release.")
          .font(.system(size: 13.5, weight: .regular))
          .foregroundStyle(palette.textMuted)
      } else {
        VStack(alignment: .leading, spacing: 9) {
          ForEach(entry.blocks) { block in
            switch block.kind {
            case .heading(let heading):
              Text(heading)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .padding(.top, 4)
            case .bullet(let text):
              HStack(alignment: .top, spacing: 10) {
                Circle()
                  .fill(palette.accent)
                  .frame(width: 4.5, height: 4.5)
                  .padding(.top, 7)
                  .accessibilityHidden(true)
                Text(text)
                  .font(.system(size: 13.5, weight: .regular))
                  .lineSpacing(3)
                  .foregroundStyle(palette.textMuted)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            case .paragraph(let text):
              Text(text)
                .font(.system(size: 13.5, weight: .regular))
                .lineSpacing(3)
                .foregroundStyle(palette.textMuted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
#endif
