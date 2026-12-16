// cancel-probe <how> <script> <pid file>: starts the script the way the models start a backend
// command (Foundation's Process, /bin/zsh, its output on a pipe), waits until the script's step
// has written its process id into the file, stops the command, and prints what happened as
// name=value lines. `how` is how it is stopped:
//   stop        Backend.stop: what every model's Cancel calls
//   terminate   Foundation's own terminate(): what QL on Mac 0.1.0's Cancel called
//   one         SIGTERM to the script's one process, nothing else: for comparison
// Built and run by app/kit/test-cancel.zsh.

import Foundation

@main
enum CancelMain {
  static func main() {
    let arguments = CommandLine.arguments
    guard arguments.count == 4, ["stop", "terminate", "one"].contains(arguments[1]) else {
      FileHandle.standardError.write(Data("usage: cancel-probe stop|terminate|one <script> <pid file>\n".utf8))
      exit(64)
    }
    let how = arguments[1], pidFile = arguments[3]
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = [arguments[2], pidFile]
    process.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    var output = Data()
    let lock = NSLock()
    pipe.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty { handle.readabilityHandler = nil } else { lock.lock(); output.append(data); lock.unlock() }
    }
    do { try process.run() } catch {
      print("started=no")
      exit(1)
    }
    // the step's program is there once its id is in the file
    var step: pid_t = 0
    let limit = Date().addingTimeInterval(10)
    while step == 0 && Date() < limit {
      step = pid_t((try? String(contentsOfFile: pidFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
      usleep(50_000)
    }
    let pid = process.processIdentifier
    print("started=yes")
    print("step_started=\(step > 0 ? "yes" : "no")")
    print("group_of_its_own=\(getpgid(pid) == pid && getpgrp() != pid ? "yes" : "no")")
    print("step_in_that_group=\(step > 0 && getpgid(step) == pid ? "yes" : "no")")
    let began = Date()
    switch how {
    case "stop": Backend.stop(process)
    case "terminate": process.terminate()
    default: kill(pid, SIGTERM)
    }
    // how soon the step's program is gone, and how soon the script
    var stepGone = -1.0
    let end = Date().addingTimeInterval(30)
    while Date() < end && (process.isRunning || (step > 0 && stepGone < 0)) {
      if step > 0 && stepGone < 0 && kill(step, 0) != 0 { stepGone = Date().timeIntervalSince(began) }
      usleep(20_000)
    }
    let ended = Date().timeIntervalSince(began)
    usleep(200_000)   // the last lines from the pipe
    lock.lock()
    let text = String(decoding: output, as: UTF8.self)
    lock.unlock()
    print("step_gone_after_ms=\(stepGone < 0 ? -1 : Int(stepGone * 1000))")
    print("ended=\(process.isRunning ? "no" : "yes")")
    print("ended_after_ms=\(Int(ended * 1000))")
    print("exit=\(process.isRunning ? -1 : process.terminationStatus)")
    print("by_signal=\(!process.isRunning && process.terminationReason == .uncaughtSignal ? "yes" : "no")")
    print("said_cancelled=\(text.contains("@error Cancelled") ? "yes" : "no")")
    if process.isRunning { kill(pid, SIGKILL) }
    if step > 0 { kill(step, SIGKILL) }
    exit(0)
  }
}
