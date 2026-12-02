import Foundation

struct ProcessResult {
    let status: Int32
    let standardOutput: String
    let standardError: String

    var combinedOutput: String {
        let parts = [standardOutput, standardError].filter { !$0.isEmpty }
        return parts.joined(separator: "\n")
    }
}

enum ProcessRunnerError: LocalizedError {
    case launchFailed(String, Error)
    case commandFailed(String, Int32, String)
    case timedOut(String, TimeInterval)

    var errorDescription: String? {
        switch self {
        case .launchFailed(let path, let error):
            return "无法运行 \(path)：\(error.localizedDescription)"
        case .commandFailed(let path, let status, let output):
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(path) 执行失败（退出码 \(status)）" + (trimmed.isEmpty ? "" : "：\(trimmed)")
        case .timedOut(let path, let timeout):
            return "\(path) 在 \(Int(timeout)) 秒内没有返回，已强制结束"
        }
    }
}

enum ProcessRunner {
    /// Runs a command and waits for it, but never forever.
    ///
    /// The two pipes are drained on background queues while the process runs:
    /// waiting for exit before reading deadlocks as soon as the child writes
    /// more than the pipe buffer (a `launchctl print` job description easily
    /// does), which used to freeze the whole app.
    @discardableResult
    static func run(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval = 10
    ) throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw ProcessRunnerError.launchFailed(executable, error)
        }

        var outputData = Data()
        var errorData = Data()
        let group = DispatchGroup()
        let drainQueue = DispatchQueue.global(qos: .utility)
        group.enter()
        drainQueue.async {
            outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        drainQueue.async {
            errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        var timedOut = false
        while process.isRunning {
            if Date() >= deadline {
                timedOut = true
                process.terminate()
                break
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        if timedOut {
            // Give SIGTERM a moment, then make sure it is really gone so the
            // pipe readers can reach EOF.
            let graceDeadline = Date().addingTimeInterval(0.5)
            while process.isRunning, Date() < graceDeadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        group.wait()

        if timedOut {
            throw ProcessRunnerError.timedOut(executable, timeout)
        }
        return ProcessResult(
            status: process.terminationStatus,
            standardOutput: String(data: outputData, encoding: .utf8) ?? "",
            standardError: String(data: errorData, encoding: .utf8) ?? ""
        )
    }

    /// Same as `run`, but off the calling thread. Use this from UI code so a
    /// slow command can never block the main thread.
    static func runAsync(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval = 10
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                do {
                    continuation.resume(returning: try run(executable, arguments, timeout: timeout))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func runCheckingStatus(_ executable: String, _ arguments: [String]) throws -> ProcessResult {
        let result = try run(executable, arguments)
        guard result.status == 0 else {
            throw ProcessRunnerError.commandFailed(executable, result.status, result.combinedOutput)
        }
        return result
    }
}
