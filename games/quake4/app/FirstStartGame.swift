import SwiftUI

struct NativeGame {
  let id: String
  let name: String
  let theme: Theme
  let header: HeaderArt
  let stage: StageArt
  let steamTitle: String
  let steamDetail: String
  let folderTitle: String
  let folderFile: String
  let freeTitle: String
  let freeDetail: String
  let freeBusy: String

  var unofficial: String {
    "Unofficial. Not made, endorsed or supported by id Software or Bethesda. Quake is a trademark of id Software LLC."
  }

  static func named(_ id: String) -> NativeGame? {
    [quake, quake2].first { $0.id == id }
  }

  static let quake = NativeGame(
    id: "quake", name: "Quake", theme: .q1,
    header: HeaderArt(
      name: "Quake",
      hero: ArtPlacement(file: "q1-steam-library-hero.jpg", box: CGRect(x: 0, y: 0, width: 480, height: 176),
                         image: CGRect(x: -240, y: -120.193, width: 1200, height: 387.552)),
      logo: ArtPlacement(file: "q1-steam-logo.png", box: CGRect(x: 22, y: 124, width: 248, height: 26),
                         image: CGRect(x: 0, y: -4.647, width: 248, height: 139.698))),
    stage: StageArt(
      name: "Quake",
      logo: ArtPlacement(file: "q1-steam-logo.png", box: CGRect(x: 0, y: 0, width: 230, height: 24),
                         image: CGRect(x: 0.375, y: -4.296, width: 229.248, height: 128.952)),
      backdrop: ArtPlacement(file: "q1-steam-library-hero.jpg", box: CGRect(x: 0, y: 0, width: 944, height: 338),
                             image: CGRect(x: -365.368, y: -101.4, width: 1674.656, height: 540.8))),
    steamTitle: "Steam's Quake", steamDetail: "The whole game: all four episodes.",
    folderTitle: "A folder with pak1.pak", folderFile: "pak1.pak",
    freeTitle: "The shareware", freeDetail: "Free. Episode one and online play.", freeBusy: "Downloading nQuake…")

  static let quake2 = NativeGame(
    id: "quake2", name: "Quake II", theme: .q2,
    header: HeaderArt(
      name: "Quake II",
      hero: ArtPlacement(file: "q2-steam-library-hero.jpg", box: CGRect(x: 0, y: 0, width: 480, height: 176),
                         image: CGRect(x: -38.697, y: -40.005, width: 774.24, height: 250.096)),
      logo: ArtPlacement(file: "q2-steam-logo.png", box: CGRect(x: 22, y: 122, width: 262, height: 28),
                         image: CGRect(x: -16.856, y: -69.44, width: 294.488, height: 163.912))),
    stage: StageArt(
      name: "Quake II",
      logo: ArtPlacement(file: "q2-steam-logo.png", box: CGRect(x: 0, y: 0, width: 222, height: 24),
                         image: CGRect(x: -14.43, y: -59.431, width: 249.528, height: 140.322)),
      backdrop: ArtPlacement(file: "q2-steam-library-hero.jpg", box: CGRect(x: 0, y: 0, width: 944, height: 338),
                             image: CGRect(x: -182.194, y: -33.8, width: 1308.384, height: 422.5))),
    steamTitle: "Steam's Quake II", steamDetail: "The whole game.",
    folderTitle: "A folder with baseq2", folderFile: "pak0.pak",
    freeTitle: "The demo", freeDetail: "Free. The first three levels, no online play.", freeBusy: "Downloading the Demo…")
}
