#if canImport(AppKit)
import AppKit
#else
import Foundation
import FoundationNetworking

extension LauncherProfile {
  static let q1 = LauncherProfile(
    key: "q1", gameID: "quake-metal", displayName: "Quake", releasePrefix: "quake1-v", repository: "jdrly/onmac-io"
  )
  static let q2 = LauncherProfile(
    key: "q2", gameID: "quake2-native", displayName: "Quake II", releasePrefix: "quake2-v", repository: "jdrly/onmac-io"
  )
}
#endif

@main
enum ReleaseTests {
  static let endpoint = "https://api.github.com/repos/jdrly/onmac-io/releases?per_page=100"
  static let next = ["Link": "<\(endpoint)&page=2>; rel=\"next\""]
  static let first = #"""
    [
      {"tag_name":"quake1-v2","draft":false,"prerelease":false,"html_url":"https://github.com/r/2","body":null,"published_at":"2026-04-02T00:00:00Z"},
      {"tag_name":"quake2-v3","draft":false,"prerelease":false,"html_url":"https://github.com/other","name":"Quake 3"},
      {"tag_name":"Quake1-v3","draft":false,"prerelease":false,"html_url":"https://github.com/case"},
      {"tag_name":"quake1-v4","draft":true,"prerelease":false,"html_url":"https://github.com/draft"},
      {"tag_name":"quake1-v5","draft":false,"prerelease":true,"html_url":"https://github.com/pre"},
      {"tag_name":"quake1-v6","draft":false,"prerelease":false,"html_url":"file:///tmp/unsafe"},
      {"tag_name":"quake1-vquake1-v7","draft":false,"prerelease":false,"html_url":"https://github.com/r/7"}
    ]
    """#
  static let second = #"""
    [
      {"tag_name":"quake1-v8","draft":false,"prerelease":false,"html_url":"https://github.com/r/8","published_at":"2026-04-08T00:00:00Z"},
      {"tag_name":"quake1-v3","draft":false,"prerelease":false,"html_url":"https://github.com/r/3","name":"Launcher fixes","body":"## Changes\r\n- **Fast** startup\n+ Fix `FPS`\n\nMore\ndetails","published_at":"2026-04-03T00:00:00Z"}
    ]
    """#

  static func reply(
    _ request: URLRequest, _ json: String, status: Int = 200, headers: [String: String] = [:]
  ) -> (Data, URLResponse) {
    precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
    precondition(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
    return (Data(json.utf8), HTTPURLResponse(
      url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers
    )!)
  }

  #if canImport(AppKit)
  @MainActor
  static func render(to folder: URL) throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    precondition(Kit.registerFonts())
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for screen in [LauncherFixtureScreen.updateAvailable, .patchNotes, .patchNotesEmpty, .patchNotesError] {
      let file = folder.appending(path: screen.rawValue + ".png")
      KitPicture.write(
        LauncherFixtures.makeRenderView(screen: screen), background: LauncherProfile.q1.palette.base, to: file
      )
      KitPicture.finish()
      precondition(FileManager.default.fileExists(atPath: file.path))
    }
  }
  #endif

  static func checkWatchTiming() {
    let override = ["FIRSTSTART_STABILITY_SECS": "0.25", "FIRSTSTART_POLL_SECS": "0.1"]
    let standard = LauncherWatchTiming.resolve(arguments: ["FirstStart", "--drive"], environment: [:])
    precondition(standard.stability == 1.0 && standard.poll == 0.5)
    precondition(LauncherWatchTiming.resolve(arguments: ["FirstStart"], environment: override) == standard)
    for value in ["", "0", "-1", "nan", "inf", "soon"] {
      precondition(LauncherWatchTiming.resolve(
        arguments: ["FirstStart", "--drive"], environment: override.mapValues { _ in value }
      ) == standard)
    }
    let fast = LauncherWatchTiming.resolve(arguments: ["FirstStart", "--drive"], environment: override)
    precondition(fast.stability == 0.25 && fast.poll == 0.1)
    print("PASS depot watch defaults to 1.0 s stability and overrides only under --drive")
  }

  @MainActor
  static func checkKit() {
    let markdown = """
      ## Fixes
      - Wrapped bullet
        keeps `its` second line
      * Next bullet

      #204 is not
      a heading
      -
      #
      ### Last
      text
      """
    precondition(LauncherReleaseMarkdownParser.parse(markdown).map(\.kind) == [
      .heading("Fixes"), .bullet("Wrapped bullet keeps its second line"), .bullet("Next bullet"),
      .paragraph("#204 is not a heading -"), .heading("Last"), .paragraph("text"),
    ])
    precondition(Backend.reason(in: "[q1] working\n@error  No disk. \n") == "No disk.")
    precondition(Backend.reason(in: "[q1] working\n@error \n") == nil && Backend.error(in: "@error \n") == nil)
    precondition(Backend.reason(in: "one\n[q1] two\n") == "two")

    print("PASS wrapped notes and blank errors")

    #if canImport(AppKit)
    func place(_ y: CGFloat, options: Int = 20) -> (y: CGFloat, height: CGFloat) {
      LauncherSettingsMenuPanel.placement(
        options: options, trigger: CGRect(x: 0, y: y, width: 200, height: 32), height: 540
      )
    }
    precondition(place(40) == (79, 300) && place(300, options: 2) == (339, 76))
    precondition(place(480) == (173, 300))
    for y in stride(from: CGFloat(20), through: 490, by: 10) {
      let panel = place(y)
      precondition(panel.height > 0 && panel.y >= 12 && panel.y + panel.height <= 528)
      precondition(panel.y >= y + 32 || panel.y + panel.height <= y, "Menu covers its trigger at \(y)")
    }

    func rows(_ packs: [LauncherPackState], temporary: Bool) -> [String] {
      LauncherPackState.rows(packs, prefix: "", hasTempFiles: temporary, stable: true).map(\.statusText)
    }
    precondition(rows([.verified, .absent, .absent], temporary: true) == ["Verified", "Downloading", "Waiting"])
    precondition(rows([.verified, .absent], temporary: false) == ["Verified", "Waiting"])
    precondition(rows([.incomplete, .invalid], temporary: false) == ["Downloading", "Invalid"])

    let folders = LauncherLicenseLoader.defaultDirectories().map(\.standardizedFileURL.path)
    precondition(folders.first == Kit.resources.appendingPathComponent("Licenses").standardizedFileURL.path)
    precondition(Set(folders).count == folders.count)
    print("PASS menu placement, pack rows and license folder order")
    #endif
  }

  @MainActor
  static func main() async throws {
    checkWatchTiming()
    checkKit()
    #if canImport(AppKit)
    if CommandLine.arguments.count > 2 {
      try render(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    }
    #endif
    let directory = URL(fileURLWithPath: CommandLine.arguments[1])
    let client = LauncherReleaseClient(directory: directory) { request in
      if request.url?.absoluteString == endpoint { return reply(request, first, headers: next) }
      precondition(request.url?.absoluteString == endpoint + "&page=2")
      return reply(request, second, headers: next)
    }
    guard case .loaded(let entries, false) = await client.load(profile: .q1, offered: "3", installed: "2") else {
      fatalError("Expected paged history")
    }
    precondition(entries.map(\.version) == ["3", "8", "2", "quake1-v7"])
    precondition(entries.map(\.badge) == [.available, nil, .installed, nil])
    precondition(entries[0].title == "Launcher fixes")
    precondition(entries[0].blocks.map(\.kind) == [
      .heading("Changes"), .bullet("Fast startup"), .bullet("Fix FPS"), .paragraph("More details")
    ])
    precondition(entries[2].blocks.isEmpty && entries[2].title == "Quake 2")
    let live = LauncherReleasesModel.github(profile: .q1, offeredVersion: "3")
    precondition(live.link(for: .loaded(entries: entries)).absoluteString == "https://github.com/r/3")
    print("PASS paginated stable tags, exact versions, release order, Markdown and empty body")

    let onePage = LauncherReleaseClient(directory: directory.appending(path: "one-page")) { request in
      precondition(request.url?.absoluteString == endpoint)
      return reply(request, first, headers: next)
    }
    guard case .loaded = await onePage.load(profile: .q1, offered: "2", installed: "3-dev.1") else {
      fatalError("Expected one page for a preview build")
    }

    let (started, signal) = AsyncStream<Void>.makeStream()
    let interrupted = LauncherReleaseClient(directory: directory) { request in
      if request.url?.absoluteString == endpoint { return reply(request, first, headers: next) }
      signal.yield(())
      try await Task.sleep(for: .seconds(10))
      return reply(request, "[]")
    }
    let task = Task {
      defer { signal.finish() }
      return await interrupted.load(profile: .q1, offered: "3", installed: "2")
    }
    for await _ in started { break }
    task.cancel()
    let cancelled = await task.value
    precondition(cancelled == nil)
    let offline = LauncherReleaseClient(directory: directory) { _ in throw URLError(.notConnectedToInternet) }
    guard case .failed(let message, let cached) = await offline.load(profile: .q1, offered: "8", installed: "3") else {
      fatalError("Expected stale notes")
    }
    precondition(message.contains("offline") && message.contains("cached"))
    precondition(cached.map(\.version) == ["8", "3", "2", "quake1-v7"])
    precondition(cached.map(\.badge) == [.available, .installed, nil, nil])
    let other = await offline.load(profile: .q2, offered: "3", installed: nil)
    precondition(other?.entries.isEmpty == true)
    print("PASS interrupted second page, cache fallback, badge refresh and game isolation")

    for code in [403, 429] {
      let limited = LauncherReleaseClient(directory: directory) { request in
        reply(request, "{}", status: code, headers: ["X-RateLimit-Remaining": "0"])
      }
      guard case .failed(let error, let fallback) = await limited.load(profile: .q1, offered: "3", installed: "2") else {
        fatalError("Expected rate limit")
      }
      precondition(error.contains("limit") && fallback == entries)
    }
    let result = await client.load(profile: .q1, offered: "9", installed: "1")!
    precondition(result.entries.count == 4)
    let missing = LauncherReleasesModel(
      state: result, installedVersion: "1", offeredVersion: "9", githubURL: LauncherProfile.q1.releasesFallbackURL
    )
    precondition(missing.missingVersions(in: result.entries) == ["9", "1"])
    precondition(missing.link(for: result) == LauncherProfile.q1.releasesFallbackURL)
    for version in ["4-dev.1", "4-rc.2"] {
      let preview = LauncherReleasesModel(
        state: result, installedVersion: version, offeredVersion: "9", githubURL: missing.githubURL
      )
      precondition(preview.missingVersions(in: result.entries) == ["9"])
    }
    let blank = LauncherReleasesModel.github(profile: .q1, offeredVersion: " ")
    precondition(blank.offeredVersion == nil)
    let empty = LauncherReleaseClient(directory: directory) { request in reply(request, "[]") }
    let cleared = await empty.load(profile: .q1, offered: "3", installed: "2")
    precondition(cleared == .empty)
    let afterEmpty = await offline.load(profile: .q1, offered: "3", installed: "2")
    precondition(afterEmpty?.entries.isEmpty == true)
    print("PASS rate limits, missing versions, link fallback and empty response")
  }
}
