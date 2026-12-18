import Foundation

enum Backend {
  static func capture(script: URL, arguments: [String], environment: [String: String]) async -> String {
    await run(script: script, arguments: arguments, environment: environment).output
  }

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

  static func values(_ output: String) -> [String: String] {
    var values: [String: String] = [:]
    for line in output.split(separator: "\n") {
      guard let eq = line.firstIndex(of: "=") else { continue }
      values[String(line[line.startIndex..<eq])] = String(line[line.index(after: eq)...])
    }
    return values
  }

  static func stop(_ process: Process) {
    guard process.isRunning else { return }
    let pid = process.processIdentifier
    if pid > 1, getpgid(pid) == pid, getpgrp() != pid {
      killpg(pid, SIGTERM)
    } else {
      process.terminate()
    }
  }

  static func error(in output: String) -> String? {
    output.split(separator: "\n").last { $0.hasPrefix("@error ") }.map { String($0.dropFirst(7)) }
  }

  static func reason(in output: String) -> String? {
    if let error = error(in: output) { return error }
    guard var line = output.split(separator: "\n").last.map(String.init) else { return nil }
    if line.hasPrefix("["), let end = line.firstIndex(of: "]") {
      line = String(line[line.index(after: end)...]).trimmingCharacters(in: .whitespaces)
    }
    return line.isEmpty ? nil : line
  }
}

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
