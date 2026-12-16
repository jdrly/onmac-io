// What every launcher needs to follow its backend script.

import Foundation

enum Backend {
  // Runs the script with the arguments and gives back all it printed. Never on the main thread.
  static func capture(script: URL, arguments: [String], environment: [String: String]) async -> String {
    await run(script: script, arguments: arguments, environment: environment).output
  }

  // The same, with how it ended (0 is success; -1 when it could not be started)
  static func run(script: URL, arguments: [String], environment: [String: String]) async -> (output: String, code: Int32) {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [script.path] + arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
          try process.run()
          let data = pipe.fileHandleForReading.readDataToEndOfFile()
          process.waitUntilExit()
          continuation.resume(returning: (String(decoding: data, as: UTF8.self), process.terminationStatus))
        } catch {
          continuation.resume(returning: ("@error \(error.localizedDescription)", -1))
        }
      }
    }
  }

  // The name=value lines of a status
  static func values(_ output: String) -> [String: String] {
    var values: [String: String] = [:]
    for line in output.split(separator: "\n") {
      guard let eq = line.firstIndex(of: "=") else { continue }
      values[String(line[line.startIndex..<eq])] = String(line[line.index(after: eq)...])
    }
    return values
  }

  // Stops a backend command that runs, with everything it started: SIGTERM to its process
  // group. One signal to the script's own process is not enough: a shell holds a signal's trap
  // back until the program it is waiting for has ended, so a download or a Wine step would run
  // on to its end before the script noticed (the shared backend acts at once since it sets
  // traps_async; QL on Mac 0.1.0's does not).
  // Foundation starts a task as the leader of a process group of its own, and its `terminate`
  // signals that group (measured: app/kit/test-cancel.zsh). This says it outright, so that it
  // does not rest on that default; a task that is not the leader of a group of its own gets
  // the one signal, never this app's own group.
  static func stop(_ process: Process) {
    guard process.isRunning else { return }
    let pid = process.processIdentifier
    if pid > 1, getpgid(pid) == pid, getpgrp() != pid {
      killpg(pid, SIGTERM)
    } else {
      process.terminate()
    }
  }

  // The last "@error" line of what a command printed
  static func error(in output: String) -> String? {
    output.split(separator: "\n").last { $0.hasPrefix("@error ") }.map { String($0.dropFirst(7)) }
  }

  // Why a script that ended badly says it did: its "@error" line, or its last line without
  // the script's own tag in front ("[q1] no pak1.pak in ..." gives the sentence)
  static func reason(in output: String) -> String? {
    if let error = error(in: output) { return error }
    guard var line = output.split(separator: "\n").last.map(String.init) else { return nil }
    if line.hasPrefix("["), let end = line.firstIndex(of: "]") {
      line = String(line[line.index(after: end)...]).trimmingCharacters(in: .whitespaces)
    }
    return line.isEmpty ? nil : line
  }
}

// Splits a byte stream into lines (the pipe hands over arbitrary chunks). From GW2 on Mac's app.
final class LineReader: @unchecked Sendable {
  private var buffer = Data()
  private let lock = NSLock()
  private let emit: (String) -> Void

  init(emit: @escaping (String) -> Void) { self.emit = emit }

  func feed(_ data: Data) {
    lock.lock()
    buffer.append(data)
    var lines: [String] = []
    while let nl = buffer.firstIndex(of: 0x0A) {
      lines.append(String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self))
      buffer.removeSubrange(buffer.startIndex...nl)
    }
    lock.unlock()
    lines.forEach(emit)
  }

  func finish() {
    lock.lock()
    let rest = buffer.isEmpty ? nil : String(decoding: buffer, as: UTF8.self)
    buffer.removeAll()
    lock.unlock()
    if let rest { emit(rest) }
  }
}
