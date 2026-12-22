import Foundation

enum Q1NativeFlavor: String, CaseIterable, Sendable {
  case rerelease, classic

  var label: String { self == .classic ? "Original" : "Rerelease" }
}

enum Q1NativeGame: Hashable, Sendable {
  case quakeWorld
  case single(Q1NativeFlavor, String)

  init?(_ id: String) {
    if id == "qw" {
      self = .quakeWorld
      return
    }
    let parts = id.split(separator: "/", maxSplits: 1).map(String.init)
    guard parts.count == 2, let flavor = Q1NativeFlavor(rawValue: parts[0]) else { return nil }
    self = .single(flavor, parts[1])
  }

  var id: String {
    switch self {
    case .quakeWorld: return "qw"
    case .single(let flavor, let name): return "\(flavor.rawValue)/\(name)"
    }
  }
}

struct Q1NativeSinglePlayer: Sendable {
  struct Entry: Equatable, Sendable {
    let game: Q1NativeGame
    let title: String
  }

  static let campaigns: [(name: String, title: String)] = [
    ("id1", "Quake"),
    ("hipnotic", "Scourge of Armagon"),
    ("rogue", "Dissolution of Eternity"),
    ("dopa", "Dimension of the Past"),
    ("mg1", "Dimension of the Machine"),
    ("mg3", "Dawn of the Machine"),
  ]

  let status: [String: String]
  let installed: Set<Q1NativeGame>
  let importable: Set<Q1NativeGame>
  private let mods: [Q1NativeGame: String]

  init(status: [String: String]) {
    func list(_ key: String) -> [String] {
      (status[key] ?? "").split(separator: ",").map(String.init)
    }
    let imported = Set(list("sp_installed").compactMap(Q1NativeGame.init))
    var mods: [Q1NativeGame: String] = [:]
    for flavor in Q1NativeFlavor.allCases where imported.contains(.single(flavor, "id1")) {
      for item in list("sp_\(flavor.rawValue)_mods") {
        guard let colon = item.lastIndex(of: ":") else { continue }
        mods[.single(flavor, String(item[..<colon]))] = String(item[item.index(after: colon)...])
      }
    }
    self.status = status
    self.mods = mods
    installed = imported.union(mods.keys)
    importable = Set(list("sp_available").compactMap(Q1NativeGame.init).filter { game in
      guard case .single(let flavor, let name) = game else { return false }
      return status["sp_\(flavor.rawValue)_ready"] == "1" || (name != "id1" && imported.contains(.single(flavor, "id1")))
    })
  }

  static func title(of name: String) -> String? {
    campaigns.first { $0.name == name }?.title
  }

  static func modName(for folder: String) -> String {
    let safe = folder.map { $0.isASCII && ($0.isLetter || $0.isNumber || "_-+.".contains($0)) ? $0 : "-" }
    return String(String(safe).drop { "-+.".contains($0) }.prefix(63))
  }

  var isKnown: Bool { status["sp_schema"] == "1" }

  var isDownloading: Bool {
    Q1NativeFlavor.allCases.contains { flavor in
      Self.campaigns.contains { state(flavor, $0.name) == "growing" }
    }
  }

  var modFlavors: [Q1NativeFlavor] {
    Q1NativeFlavor.allCases.filter { installed.contains(.single($0, "id1")) }
  }

  func entries(keeping pick: Q1NativeGame) -> [Entry] {
    var entries: [Entry] = []
    for campaign in Self.campaigns {
      let owned = Q1NativeFlavor.allCases.filter { installed.contains(.single($0, campaign.name)) }
      if owned.isEmpty {
        entries.append(Entry(game: .single(bestFlavor(for: campaign.name), campaign.name), title: "\(campaign.title) (not imported)"))
      }
      for flavor in owned {
        entries.append(Entry(game: .single(flavor, campaign.name), title: owned.count > 1 ? "\(campaign.title) (\(flavor.label))" : campaign.title))
      }
    }
    for game in mods.keys.sorted(by: { $0.id.localizedStandardCompare($1.id) == .orderedAscending }) {
      guard case .single(let flavor, let name) = game else { continue }
      entries.append(Entry(game: game, title: modFlavors.count > 1 ? "\(name) (\(flavor.label))" : name))
    }
    if case .single(_, let name) = pick, Self.title(of: name) == nil, mods[pick] == nil {
      entries.append(Entry(game: pick, title: "\(name) (missing)"))
    }
    return entries
  }

  func resolve(_ pick: Q1NativeGame) -> Q1NativeGame {
    guard case .single(_, let name) = pick, !installed.contains(pick), Self.title(of: name) != nil else { return pick }
    return entries(keeping: pick).first { entry in
      if case .single(_, name) = entry.game { return true }
      return false
    }?.game ?? pick
  }

  var firstChoice: Q1NativeGame {
    let games = entries(keeping: .quakeWorld).map(\.game)
    return games.first(where: installed.contains) ?? games.first(where: importable.contains) ?? games[0]
  }

  func importArguments(for game: Q1NativeGame) -> [String]? {
    guard importable.contains(game), case .single(let flavor, _) = game else { return nil }
    if let folder = status["sp_folder"] { return ["sp", "import", "folder", folder] }
    switch source(of: flavor) {
    case "depot": return ["sp", "import", "depot"]
    case "steam": return ["sp", "import", "steam"]
    case "folder": return ["sp", "import", "folder", directory(of: flavor)]
    default: return nil
    }
  }

  func source(of flavor: Q1NativeFlavor) -> String { status["sp_\(flavor.rawValue)_source"] ?? "" }
  func directory(of flavor: Q1NativeFlavor) -> String { status["sp_\(flavor.rawValue)_dir"] ?? "" }

  func files(for game: Q1NativeGame) -> [(name: String, state: String)] {
    guard case .single(let flavor, let name) = game else { return [] }
    var files = [(name: "Quake", state: state(flavor, "id1"))]
    if flavor == .rerelease { files.append((name: "QuakeEX.kpf", state: state(flavor, "kpf"))) }
    if name != "id1" { files.append((name: Self.title(of: name) ?? name, state: state(flavor, name))) }
    return files
  }

  func summary(of game: Q1NativeGame) -> String {
    guard case .single(let flavor, let name) = game else { return "" }
    let files = flavor == .classic ? "original" : "rerelease"
    if let kind = mods[game] {
      return kind == "local" ? "Your mod, played with the \(files) files." : "Downloaded add-on, played with the \(files) files."
    }
    if installed.contains(game) { return "Played with your \(files) files." }
    let title = Self.title(of: name) ?? name
    if importable.contains(game) {
      return "\(title) is ready to import. Quake copies the files and leaves your originals in place."
    }
    return need(flavor, name, title)
  }

  private func need(_ flavor: Q1NativeFlavor, _ name: String, _ title: String) -> String {
    let base = installed.contains(.single(flavor, "id1"))
    guard Self.title(of: name) != nil else {
      return base
        ? "This mod is no longer in Quake. Add it again or choose another game."
        : "This mod needs Quake (\(flavor.label)). Add your game files first."
    }
    let problems = (status["sp_problem"] ?? "").split(separator: ",")
    if let lost = [name, "id1"].first(where: { game in problems.contains { $0.hasPrefix("installed/\(flavor.rawValue)/\(game)/") } }) {
      return "The imported files of \(Self.title(of: lost) ?? lost) changed or are missing. Add them again."
    }
    let states = files(for: .single(flavor, name)).map(\.state).suffix(base ? 1 : 3)
    if states.contains("growing") {
      return "\(title) is still downloading. It can be imported once the files are complete."
    }
    if states.contains("unreadable") || problems.contains(where: { ["depot:unreadable", "steam:unreadable", "folder:unreadable"].contains($0) }) {
      return "Quake is not allowed to read these files. Allow access to the folder or choose another one."
    }
    if let broken = states.first(where: { $0 != "ok" && $0 != "missing" }) {
      return "The files of \(title) are incomplete or damaged (\(broken)). Verify them in Steam or choose another folder."
    }
    if state(flavor, "id1") == "ok", flavor == .rerelease, state(flavor, "kpf") == "missing", !base {
      return "The rerelease also needs QuakeEX.kpf. Choose the folder that contains it."
    }
    if name != "id1", state(flavor, name) == "ok" {
      return "\(title) also needs the base game. Add the folder that contains both."
    }
    if status["sp_folder"] != nil {
      return "\(title) is not in this folder. Choose the folder that contains it."
    }
    return "\(title) is not imported yet. Add it from Steam or from a folder with your copy."
  }

  private func state(_ flavor: Q1NativeFlavor, _ name: String) -> String {
    status["sp_\(flavor.rawValue)_\(name)"] ?? "missing"
  }

  private func bestFlavor(for name: String) -> Q1NativeFlavor {
    let flavors: [Q1NativeFlavor] = ["dopa", "mg1", "mg3"].contains(name) ? [.rerelease] : Q1NativeFlavor.allCases
    return flavors.first { importable.contains(.single($0, name)) }
      ?? flavors.first { state($0, name) != "missing" }
      ?? flavors.first { installed.contains(.single($0, "id1")) }
      ?? flavors[flavors.count - 1]
  }
}
