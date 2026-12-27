import Foundation

/// Asks the user's own Claude Code for its `/usage` report.
/// fnota never reads Claude credentials, and the command does not call a model.
actor ClaudeUsageClient {
    enum ClientError: Error {
        /// Signed out, API-key billing, or a version without the structured report.
        case noPlanReport
        case unavailable
    }

    static func locateClaude() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                "\(home)/.claude/local/claude"]
            .first(where: FileManager.default.isExecutableFile(atPath:))
            .map(URL.init(fileURLWithPath:))
    }

    func fetch(executable: URL) async throws -> UsageSnapshot {
        try Task.checkCancellation()
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        // Skip the user's hooks, plugins, MCP servers and tools; leave no session behind.
        process.arguments = ["-p", "/usage", "--output-format", "stream-json", "--verbose",
                             "--no-session-persistence", "--strict-mcp-config",
                             "--setting-sources=", "--tools="]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        // npm installations may need the node executable next to claude.
        environment["PATH"] = [executable.deletingLastPathComponent().path, environment["PATH"] ?? "/usr/bin:/bin"]
            .joined(separator: ":")
        environment["DISABLE_AUTOUPDATER"] = "1"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        try process.run()
        // Close the unused parent end so process exit produces EOF.
        try? output.fileHandleForWriting.close()

        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: timeout)
        defer {
            timeout.cancel()
            if process.isRunning { process.terminate() }
        }

        return try await withTaskCancellationHandler {
            try await readReport(output.fileHandleForReading)
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private func readReport(_ output: FileHandle) async throws -> UsageSnapshot {
        let decoder = JSONDecoder()
        for try await line in output.bytes.lines {
            guard let message = try? decoder.decode(ClaudeUsageLine.self, from: Data(line.utf8)) else { continue }
            if let report = message.usage_report {
                guard let snapshot = report.snapshot else { throw ClientError.unavailable }
                return snapshot
            }
            if message.type == "result" { throw ClientError.noPlanReport }
        }
        throw ClientError.unavailable
    }
}
