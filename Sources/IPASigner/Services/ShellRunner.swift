import Foundation

public struct ShellResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public var stdoutString: String {
        String(data: stdout, encoding: .utf8) ?? ""
    }

    public var stderrString: String {
        String(data: stderr, encoding: .utf8) ?? ""
    }

    public var combinedOutput: String {
        let out = stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        let err = stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.isEmpty { return err }
        if err.isEmpty { return out }
        return "\(out)\n\(err)"
    }
}

public enum ShellError: LocalizedError {
    case nonZeroExit(command: String, exitCode: Int32, output: String)

    public var errorDescription: String? {
        switch self {
        case let .nonZeroExit(command, exitCode, output):
            if output.isEmpty {
                return "命令执行失败 (\(exitCode)): \(command)"
            }
            return "命令执行失败 (\(exitCode)): \(command)\n\(output)"
        }
    }
}

public enum ShellRunner {
    public static func run(
        _ executable: String,
        arguments: [String],
        currentDirectory: URL? = nil,
        stdinData: Data? = nil
    ) async throws -> ShellResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                if let currentDirectory {
                    process.currentDirectoryURL = currentDirectory
                }

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                var stdinPipe: Pipe?
                if stdinData != nil {
                    let pipe = Pipe()
                    process.standardInput = pipe
                    stdinPipe = pipe
                }

                var stdoutData = Data()
                var stderrData = Data()
                let group = DispatchGroup()

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                if let stdinData, let stdinPipe {
                    DispatchQueue.global(qos: .userInitiated).async {
                        stdinPipe.fileHandleForWriting.write(stdinData)
                        try? stdinPipe.fileHandleForWriting.close()
                    }
                }

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                process.waitUntilExit()
                group.wait()

                let result = ShellResult(
                    exitCode: process.terminationStatus,
                    stdout: stdoutData,
                    stderr: stderrData
                )
                continuation.resume(returning: result)
            }
        }
    }

    @discardableResult
    public static func runChecked(
        _ executable: String,
        arguments: [String],
        currentDirectory: URL? = nil,
        stdinData: Data? = nil
    ) async throws -> ShellResult {
        let result = try await run(
            executable,
            arguments: arguments,
            currentDirectory: currentDirectory,
            stdinData: stdinData
        )
        guard result.exitCode == 0 else {
            let cmd = ([executable] + arguments).joined(separator: " ")
            throw ShellError.nonZeroExit(command: cmd, exitCode: result.exitCode, output: result.combinedOutput)
        }
        return result
    }
}
