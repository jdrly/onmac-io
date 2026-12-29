import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

actor LauncherReleaseClient {
  static let shared = LauncherReleaseClient()
  typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

  private struct Release: Codable {
    let tag_name: String
    let name: String?
    let body: String?
    let published_at: Date?
    let html_url: String?
    let draft: Bool
    let prerelease: Bool

    var link: URL? {
      guard let html_url, let url = URL(string: html_url),
            url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com" else { return nil }
      return url
    }
  }

  private enum Failure: Error { case rateLimit, unavailable }

  private let directory: URL
  private let fetch: Fetch

  private static var cacheRoot: URL {
    #if os(Linux)
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cache")
    #else
    URL.cachesDirectory
    #endif
  }

  init(
    directory: URL = LauncherReleaseClient.cacheRoot.appending(path: "onmac/releases"),
    fetch: @escaping Fetch = { try await URLSession.shared.data(for: $0) }
  ) {
    self.directory = directory
    self.fetch = fetch
  }

  func load(
    profile: LauncherProfile, offered: String?, installed: String?
  ) async -> LauncherReleasesState? {
    let file = directory.appending(path: profile.repository).appending(path: profile.releasePrefix + ".json")
    let releases: [Release]
    var failure: String?
    do {
      let versions = Set([offered, installed].compactMap { $0 }.filter { !LauncherReleasesModel.isPreview($0) })
      releases = try await history(profile, versions: versions)
      if Task.isCancelled { return nil }
      try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? JSONEncoder().encode(releases).write(to: file, options: .atomic)
    } catch {
      if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
        return nil
      }
      switch error {
      case Failure.rateLimit:
        failure = "GitHub’s request limit was reached. Try again later."
      case let error as URLError where error.code == .notConnectedToInternet:
        failure = "You’re offline. Reconnect to load release notes."
      default:
        failure = "Could not load release notes from GitHub."
      }
      releases = (try? JSONDecoder().decode([Release].self, from: Data(contentsOf: file))) ?? []
    }

    var entries: [LauncherReleaseEntry] = []
    var seen = Set<String>()
    for release in releases {
      guard let url = release.link, seen.insert(release.tag_name).inserted else { continue }
      let version = String(release.tag_name.dropFirst(profile.releasePrefix.count))
      let title = release.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      entries.append(LauncherReleaseEntry(
        id: release.tag_name, tagName: release.tag_name, version: version,
        title: title.isEmpty ? "\(profile.displayName) \(version)" : title,
        badge: version == offered ? .available : version == installed ? .installed : nil,
        publishedAt: release.published_at, url: url,
        blocks: LauncherReleaseMarkdownParser.parse(release.body ?? "")
      ))
    }
    entries.sort {
      if ($0.badge == .available) != ($1.badge == .available) { return $0.badge == .available }
      return ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast)
    }
    if let failure {
      return .failed(message: failure + (entries.isEmpty ? "" : " Showing cached notes."), cached: entries)
    }
    return entries.isEmpty ? .empty : .loaded(entries: entries)
  }

  private func history(_ profile: LauncherProfile, versions: Set<String>) async throws -> [Release] {
    let endpoint = "https://api.github.com/repos/\(profile.repository)/releases?per_page=100"
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    var releases: [Release] = []
    var missing = Set(versions.map { profile.releasePrefix + $0 })
    var page = 1
    while true {
      try Task.checkCancellation()
      guard let url = URL(string: page == 1 ? endpoint : "\(endpoint)&page=\(page)") else {
        throw Failure.unavailable
      }
      var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
      request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
      let (data, response) = try await fetch(request)
      try Task.checkCancellation()
      guard let http = response as? HTTPURLResponse else { throw Failure.unavailable }
      let limited = http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
        || http.value(forHTTPHeaderField: "Retry-After") != nil
      if http.statusCode == 429 || (http.statusCode == 403 && limited) { throw Failure.rateLimit }
      guard http.statusCode == 200 else { throw Failure.unavailable }
      let items = try decoder.decode([Release].self, from: data)
      let matches = items.filter {
        !$0.draft && !$0.prerelease && $0.tag_name.hasPrefix(profile.releasePrefix)
          && $0.tag_name != profile.releasePrefix && $0.link != nil
      }
      releases += matches
      missing.subtract(matches.map(\.tag_name))
      if missing.isEmpty && !releases.isEmpty { return releases }
      guard !items.isEmpty, let links = http.value(forHTTPHeaderField: "Link"),
            let next = links.split(separator: ",").first(where: { $0.contains("rel=\"next\"") }),
            next.split(whereSeparator: { "?&>".contains($0) }).contains(where: { $0 == "page=\(page + 1)" })
      else { return releases }
      page += 1
    }
  }
}
