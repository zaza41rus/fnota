import Foundation

actor CodexAppServerClient {
    enum ClientError: Error {
        case codexNotFound
        case emptyResponse
    }

    private let decoder = JSONDecoder()

    func fetchRateLimits(appURL: URL?) async throws -> UsageSnapshot {
        try Task.checkCancellation()
        guard let executableURL = locateCodex(appURL: appURL) else {
            throw ClientError.codexNotFound
        }

        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = executableURL
        process.arguments = ["app-server"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        try process.run()
        // Close the unused parent ends so process exit produces EOF.
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()

        let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: timeout)
        defer {
            timeout.cancel()
            if process.isRunning { process.terminate() }
            try? input.fileHandleForWriting.close()
        }

        return try await withTaskCancellationHandler {
            try await readLimits(input: input.fileHandleForWriting, output: output.fileHandleForReading)
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    private func readLimits(input: FileHandle, output: FileHandle) async throws -> UsageSnapshot {
        try send([
            "method": "initialize",
            "id": 0,
            "params": [
                "clientInfo": [
                    "name": "fnota",
                    "title": "fnota",
                    "version": "0.1.0"
                ]
            ]
        ], to: input)

        for try await line in output.bytes.lines {
            guard let data = line.data(using: .utf8),
                  let envelope = try? decoder.decode(RateLimitsEnvelope.self, from: data) else {
                continue
            }

            if let error = envelope.error, envelope.id == 0 || envelope.id == 1 { throw error }
            if envelope.id == 0 {
                try send(["method": "initialized", "params": [:]], to: input)
                try send(["method": "account/rateLimits/read", "id": 1], to: input)
            } else if envelope.id == 1 {
                guard let result = envelope.result else { throw ClientError.emptyResponse }
                return try UsageSnapshot(result: result)
            }
        }

        throw ClientError.emptyResponse
    }

    private func send(_ object: [String: Any], to handle: FileHandle) throws {
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(0x0A)
        try handle.write(contentsOf: data)
    }

    private func locateCodex(appURL: URL?) -> URL? {
        let bundledPaths = [
            "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "Contents/Resources/codex",
            "Contents/Resources/codex-cli"
        ]
        let bundled = appURL.map { url in bundledPaths.map { url.appendingPathComponent($0) } } ?? []
        let installed = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"].map(URL.init(fileURLWithPath:))
        return (bundled + installed).first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
