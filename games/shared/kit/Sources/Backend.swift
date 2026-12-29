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
    errorLine(in: output).flatMap { $0.isEmpty ? nil : $0 }
  }

  private static func errorLine(in output: String) -> String? {
    output.split(separator: "\n").last { $0.hasPrefix("@error ") }
      .map { $0.dropFirst(7).trimmingCharacters(in: .whitespaces) }
  }

  static func reason(in output: String) -> String? {
    if let line = errorLine(in: output) { return line.isEmpty ? nil : line }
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

enum BackendRunner {
  enum Outcome: Equatable, Sendable {
    case exited(Int32)
    case signalled(Int32)
    case timedOut
    case cancelled
  }

  struct Result: Sendable {
    let outcome: Outcome
    let stderrTail: String
  }

  static func run(
    executableURL: URL,
    arguments: [String] = [],
    environment: [String: String]? = nil,
    timeout: Duration? = nil,
    onLine: @escaping @Sendable (String) -> Void = { _ in }
  ) async throws -> Result {
    try await Command().run(
      executableURL: executableURL, arguments: arguments, environment: environment,
      timeout: timeout, onLine: onLine
    )
  }

  private actor Command {
    private let process = Process()
    private var outcome: Outcome?
    private var escalation: Task<Void, Never>?

    func run(
      executableURL: URL, arguments: [String], environment: [String: String]?,
      timeout: Duration?, onLine: @escaping @Sendable (String) -> Void
    ) async throws -> Result {
      let stdout = Pipe(), stderr = Pipe()
      process.executableURL = executableURL
      process.arguments = arguments
      if let environment { process.environment = environment }
      process.standardInput = FileHandle.nullDevice
      process.standardOutput = stdout
      process.standardError = stderr
      guard !Task.isCancelled else { return Result(outcome: .cancelled, stderrTail: "") }
      let exited = DispatchGroup()
      exited.enter()
      process.terminationHandler = { _ in exited.leave() }
      do {
        #if os(Linux)
        var term = sigset_t(), previous = sigset_t()
        sigemptyset(&term)
        sigaddset(&term, SIGTERM)
        pthread_sigmask(SIG_UNBLOCK, &term, &previous)
        defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }
        #endif
        try process.run()
      } catch {
        exited.leave()
        throw error
      }
      let pid = process.processIdentifier
      if getpgid(pid) != pid { setpgid(pid, pid) }

      let timer = timeout.map { duration in
        Task {
          try await Task.sleep(for: duration)
          stop(.timedOut)
        }
      }
      defer {
        timer?.cancel()
        escalation?.cancel()
      }
      let tail = await withTaskCancellationHandler {
        async let diagnostics = Self.readStderr(stderr.fileHandleForReading)
        await Self.readStdout(stdout.fileHandleForReading, onLine: onLine)
        await withCheckedContinuation { continuation in
          exited.notify(queue: .global()) { continuation.resume() }
        }
        return await diagnostics
      } onCancel: {
        Task { await self.stop(.cancelled) }
      }
      let status = process.terminationStatus
      let result = outcome ?? (process.terminationReason == .exit ? .exited(status) : .signalled(status))
      outcome = result
      return Result(outcome: result, stderrTail: tail)
    }

    private func stop(_ reason: Outcome) {
      guard outcome == nil else { return }
      outcome = reason
      let pid = process.processIdentifier
      if process.isRunning {
        Backend.stop(process)
      } else if pid > 1, pid != getpgrp() {
        killpg(pid, SIGTERM)
      }
      escalation = Task {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard !Task.isCancelled, pid > 1, pid != getpgrp() else { return }
        if killpg(pid, SIGKILL) != 0, process.isRunning { kill(pid, SIGKILL) }
      }
    }

    private static func readChunk(_ handle: FileHandle) -> Data {
      #if canImport(ObjectiveC)
      autoreleasepool { handle.availableData }
      #else
      handle.availableData
      #endif
    }

    private static func readStdout(_ handle: FileHandle, onLine: @escaping @Sendable (String) -> Void) async {
      await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          let reader = LineReader(emit: onLine)
          while true {
            let data = readChunk(handle)
            if data.isEmpty { break }
            reader.feed(data)
          }
          reader.finish()
          continuation.resume()
        }
      }
    }

    private static func readStderr(_ handle: FileHandle) async -> String {
      await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
          var tail = Data()
          while true {
            let data = readChunk(handle)
            if data.isEmpty { break }
            tail.append(data)
            if tail.count > 16_384 { tail.removeFirst(tail.count - 16_384) }
          }
          continuation.resume(returning: String(decoding: tail, as: UTF8.self))
        }
      }
    }
  }
}
