import AppKit

struct ByteProgress: Equatable, Sendable {
  let done: Int64
  let total: Int64
}

@MainActor
enum LauncherSteam {
  static let bundleID = "com.valvesoftware.steam"

  static func open(_ failed: @escaping @MainActor @Sendable (String) -> Void) -> Bool {
    let workspace = NSWorkspace.shared
    let fallback = URL(fileURLWithPath: "/Applications/Steam.app")
    let found = workspace.urlForApplication(withBundleIdentifier: bundleID)
      ?? (FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil)
    guard let app = found else {
      return URL(string: "steam://").map { workspace.open($0) } ?? false
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    workspace.openApplication(at: app, configuration: configuration) { _, error in
      guard let reason = error?.localizedDescription else { return }
      Task { @MainActor in failed(reason) }
    }
    return true
  }

  static func reveal(_ url: URL) -> Bool {
    if !FileManager.default.fileExists(atPath: url.path) {
      do {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      } catch {
        return false
      }
    }
    NSWorkspace.shared.activateFileViewerSelecting([url])
    return true
  }
}

@MainActor
final class LauncherFolderWatches {
  private var sources: [String: DispatchSourceFileSystemObject] = [:]

  func arm(_ candidates: [URL], above root: URL, changed: @escaping @MainActor () -> Void) {
    for url in candidates + [Self.nearestFolder(above: root)] {
      let path = url.path
      guard sources[path] == nil else { continue }
      let descriptor = Darwin.open(path, O_EVTONLY)
      guard descriptor >= 0 else { continue }
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: descriptor,
        eventMask: [.write, .extend, .rename, .delete, .attrib],
        queue: .main
      )
      source.setEventHandler { [weak self, weak source] in
        guard let self, let source else { return }
        if !source.data.isDisjoint(with: [.rename, .delete]) {
          source.cancel()
          self.sources[path] = nil
        }
        changed()
      }
      source.setCancelHandler { close(descriptor) }
      sources[path] = source
      source.resume()
    }
  }

  func stop() {
    for source in sources.values { source.cancel() }
    sources.removeAll()
  }

  isolated deinit {
    stop()
  }

  private static func nearestFolder(above root: URL) -> URL {
    var folder = root.deletingLastPathComponent()
    while folder.path != "/", !FileManager.default.fileExists(atPath: folder.path) {
      folder.deleteLastPathComponent()
    }
    return folder
  }
}
