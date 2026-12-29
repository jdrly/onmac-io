import Foundation
import Synchronization

@main
enum BackendRunnerTests {
  static let bash = URL(fileURLWithPath: "/bin/bash")

  static func check(_ condition: Bool, _ message: String) {
    guard condition else {
      FileHandle.standardError.write(Data("FAIL \(message)\n".utf8))
      exit(1)
    }
    print("PASS \(message)")
  }

  static func main() async throws {
    alarm(30)
    do {
      _ = try await BackendRunner.run(executableURL: URL(fileURLWithPath: "/dev/null"))
      check(false, "launch failure must throw")
    } catch {
      print("PASS launch failure")
    }
    for _ in 0..<24 {
      let quick = try await BackendRunner.run(executableURL: URL(fileURLWithPath: "/usr/bin/true"))
      precondition(quick.outcome == .exited(0))
    }

    let defaults = try await BackendRunner.run(
      executableURL: bash,
      arguments: ["-c", #"[[ -n "$HOME" && "$HOME" == "$1" ]]"#, "_", ProcessInfo.processInfo.environment["HOME"] ?? ""]
    )
    check(defaults.outcome == .exited(0), "inherit the parent environment by default")
    let replacement = try await BackendRunner.run(
      executableURL: bash, arguments: ["-c", #"[[ "$ONLY" == value && -z ${HOME+x} ]]"#],
      environment: ["ONLY": "value"]
    )
    check(replacement.outcome == .exited(0), "explicit environment replaces the parent environment")

    let lines = Mutex<[String]>([])
    let output = try await BackendRunner.run(
      executableURL: bash,
      arguments: ["-c", #"""
        printf '%s\n' "$FIRST"
        printf '%0262144d' 0 >&2
        for ((i=0;i<4096;i++)); do printf '@kv index %s\n' "$i"; done
        printf '@done'
        printf 'diagnostic' >&2
        """#],
      environment: ["FIRST": "@protocol 1"], timeout: .seconds(10)
    ) { line in lines.withLock { $0.append(line) } }
    let expected = ["@protocol 1"] + (0..<4096).map { "@kv index \($0)" } + ["@done"]
    check(output.outcome == .exited(0), "successful exit")
    check(lines.withLock { $0 == expected }, "@protocol 1, ordered @kv frames and unterminated @done")
    check(output.stderrTail.utf8.count == 16_384 && output.stderrTail.hasSuffix("diagnostic"),
          "separate bounded stderr beyond pipe capacity")

    let failure = try await BackendRunner.run(executableURL: bash, arguments: ["-c", "exit 17"])
    check(failure.outcome == .exited(CommandLine.arguments.contains("--negative") ? 0 : 17), "exit code")
    let death = try await BackendRunner.run(executableURL: bash, arguments: ["-c", "kill -KILL $$"])
    check(death.outcome == .signalled(SIGKILL) && death.stderrTail.isEmpty, "silent signal death")

    let start = ContinuousClock.now
    let timeout = try await BackendRunner.run(
      executableURL: bash, arguments: ["-c", "trap '' TERM; exec sleep 10"], timeout: .milliseconds(300)
    )
    check(timeout.outcome == .timedOut && start.duration(to: .now) < .seconds(5), "timeout escalates")

    let inherited = ContinuousClock.now
    let orphan = try await BackendRunner.run(
      executableURL: bash, arguments: ["-c", "sleep 10 >/dev/null & exit 0"], timeout: .milliseconds(500)
    )
    check(orphan.outcome == .timedOut && inherited.duration(to: .now) < .seconds(5),
          "timeout covers inherited stderr after the leader exits")

    let (stream, continuation) = AsyncStream<String>.makeStream()
    #if os(Linux)
    let shell = bash
    #else
    let shell = URL(fileURLWithPath: "/bin/zsh")
    #endif
    let command = Task {
      defer { continuation.finish() }
      return try await BackendRunner.run(
        executableURL: shell,
        arguments: ["-c", #"""
          trap 'wait "$child"; printf stopped; printf cleanup >&2; exit 130' TERM
          sleep 10 &
          child=$!
          printf '%s %s\n' "$$" "$child"
          wait "$child"
          """#], timeout: .seconds(6)
      ) { continuation.yield($0) }
    }
    var iterator = stream.makeAsyncIterator()
    let ids = await iterator.next()?.split(separator: " ").compactMap { pid_t($0) } ?? []
    check(ids.count == 2 && getpgid(ids[0]) == ids[0] && getpgid(ids[1]) == ids[0],
          "live stdout before exit and dedicated process group")
    command.cancel()
    let cancelled = try await command.value
    check(cancelled.outcome == .cancelled && cancelled.stderrTail == "cleanup", "cancel and drain stderr")
    check(await iterator.next() == "stopped", "drain cancellation handler's trailing stdout")
    check(ids.allSatisfy { kill($0, 0) == -1 && errno == ESRCH }, "leader and child gone before return")
  }
}
