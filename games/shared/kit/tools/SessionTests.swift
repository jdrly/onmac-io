import Foundation

@main
struct SessionTests {
  @MainActor static func main() throws {
    alarm(15)
    let game = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("MacOS/game")
    let owner = LauncherSession()
    var offers: [Int] = []
    owner.offerUpdate { offers.append(1) }
    try owner.launch(game: game)
    owner.offerUpdate { offers.append(2) }
    while !owner.playing {
      precondition(owner.poll() == nil)
      usleep(10000)
    }
    owner.offerUpdate {
      precondition(!owner.busy)
      offers.append(3)
    }
    precondition(offers == [1])
    try owner.end()
    precondition(owner.busy)
    var status: Int32?
    repeat {
      status = owner.poll()
      usleep(10000)
    } while status == nil
    precondition(status == 128 + SIGTERM && !owner.busy && !owner.playing)
    precondition(owner.poll() == nil && offers == [1, 3])
    print("Held update delivered once after exit")
  }
}
