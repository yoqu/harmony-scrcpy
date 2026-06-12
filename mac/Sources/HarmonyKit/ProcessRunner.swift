import Foundation

/// Result of a finished subprocess.
public struct ProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public var stdoutString: String { String(decoding: stdout, as: UTF8.self) }
    public var stderrString: String { String(decoding: stderr, as: UTF8.self) }
    public var succeeded: Bool { exitCode == 0 }
}

public enum ProcessError: Error, CustomStringConvertible {
    case launchFailed(String)
    case nonZeroExit(code: Int32, stderr: String)
    case timedOut

    public var description: String {
        switch self {
        case .launchFailed(let m): return "Failed to launch process: \(m)"
        case .nonZeroExit(let c, let s): return "Process exited with code \(c): \(s)"
        case .timedOut: return "Process timed out"
        }
    }
}

/// Thin async wrapper around `Foundation.Process`.
///
/// Provides two modes:
///  - `run` collects all stdout/stderr and returns when the process exits.
///  - `LongProcess` keeps a process alive for streaming use (video socket, persistent shell).
public enum ProcessRunner {

    /// Run a command to completion, collecting output. Optional timeout (seconds).
    public static func run(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval? = nil
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            // Collect asynchronously to avoid pipe-buffer deadlocks on large output.
            let outData = DataAccumulator()
            let errData = DataAccumulator()
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let d = handle.availableData
                if d.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    outData.append(d)
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let d = handle.availableData
                if d.isEmpty {
                    handle.readabilityHandler = nil
                } else {
                    errData.append(d)
                }
            }

            let didResume = LockedFlag()
            process.terminationHandler = { proc in
                guard didResume.setIfUnset() else { return }
                // Drain any remaining buffered data.
                let restOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                if !restOut.isEmpty { outData.append(restOut) }
                let restErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                if !restErr.isEmpty { errData.append(restErr) }
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: ProcessResult(
                    exitCode: proc.terminationStatus,
                    stdout: outData.snapshot(),
                    stderr: errData.snapshot()
                ))
            }

            do {
                try process.run()
            } catch {
                guard didResume.setIfUnset() else { return }
                continuation.resume(throwing: ProcessError.launchFailed(error.localizedDescription))
                return
            }

            if let timeout {
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning {
                        process.terminate()
                    }
                }
            }
        }
    }
}

/// Thread-safe Data accumulator.
final class DataAccumulator: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    func snapshot() -> Data { lock.lock(); defer { lock.unlock() }; return data }
}

/// One-shot flag guarding a continuation against double-resume.
final class LockedFlag: @unchecked Sendable {
    private var flag = false
    private let lock = NSLock()
    func setIfUnset() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if flag { return false }
        flag = true
        return true
    }
}
