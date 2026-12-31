import Foundation

public enum NeonError: Error, LocalizedError, Sendable {
    case api(status: Int, message: String)
    case network(String)
    case noCredentials(String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .api(let status, let message): return "Neon API \(status): \(message)"
        case .network(let message): return message
        case .noCredentials(let message): return message
        case .decoding(let message): return "Unexpected response from Neon: \(message)"
        }
    }

    public var status: Int? {
        if case .api(let status, _) = self { return status }
        return nil
    }
}

public struct HTTPResult: Sendable {
    public let status: Int
    public let body: Data
    public let retryAfter: TimeInterval?

    public init(status: Int, body: Data, retryAfter: TimeInterval? = nil) {
        self.status = status
        self.body = body
        self.retryAfter = retryAfter
    }
}

/// One authenticated way of reaching the Neon API.
public protocol NeonTransport: Sendable {
    var label: String { get }
    /// A single GET with no retrying. Non-2xx responses are returned, not thrown.
    func send(path: String, query: [URLQueryItem]) async throws -> HTTPResult
}

extension NeonTransport {
    /// GET with bounded retries on 429, 5xx and network failures.
    public func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        let maxRetries = 3
        var attempt = 0
        while true {
            var wait: TimeInterval
            do {
                let result = try await send(path: path, query: query)
                if (200..<300).contains(result.status) { return result.body }
                let error = NeonError.api(
                    status: result.status,
                    message: errorMessage(from: result.body, status: result.status)
                )
                guard result.status == 429 || result.status >= 500, attempt < maxRetries else { throw error }
                wait = min(result.retryAfter ?? backoff(attempt), 20)
            } catch NeonError.network(let message) {
                guard attempt < maxRetries else { throw NeonError.network(message) }
                wait = backoff(attempt)
            }
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            attempt += 1
        }
    }
}

private func backoff(_ attempt: Int) -> TimeInterval {
    min(0.5 * pow(2, Double(attempt)), 8) + Double.random(in: 0...0.25)
}

func errorMessage(from body: Data, status: Int) -> String {
    if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
       let message = object["message"] as? String, !message.isEmpty {
        return message
    }
    let text = String(data: body.prefix(300), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let text, !text.isEmpty { return text }
    return HTTPURLResponse.localizedString(forStatusCode: status)
}

// MARK: - Direct HTTPS with an API key

public struct APIKeyTransport: NeonTransport {
    public static let baseURL = "https://console.neon.tech/api/v2"

    let apiKey: String
    let session: URLSession
    public let label: String

    public init(apiKey: String, label: String = "API key") {
        self.apiKey = apiKey
        self.label = label
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 90
        self.session = URLSession(configuration: configuration)
    }

    public func send(path: String, query: [URLQueryItem]) async throws -> HTTPResult {
        guard var components = URLComponents(string: Self.baseURL + path) else {
            throw NeonError.network("Invalid API path: \(path)")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw NeonError.network("Invalid API path: \(path)") }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw NeonError.network("No HTTP response from Neon")
            }
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            return HTTPResult(status: http.statusCode, body: data, retryAfter: retryAfter)
        } catch let error as URLError {
            throw NeonError.network("Could not reach Neon: \(error.localizedDescription)")
        }
    }
}

// MARK: - The official `neon` CLI's signed-in session

/// Calls the API through `neon api`, the official CLI's authenticated passthrough,
/// so a browser sign-in (`neon login`) is enough and no API key has to be stored.
public struct NeonCLITransport: NeonTransport {
    public let executable: URL
    let environment: [String: String]
    /// The CLI profile to sign in with; `nil` leaves the choice to the CLI (its default).
    public let profile: String?

    public var label: String { "neon CLI session (\(executable.path))" }

    public init(executable: URL, environment: [String: String], profile: String? = nil) {
        self.executable = executable
        self.environment = environment
        self.profile = profile
    }

    static func arguments(path: String, query: [URLQueryItem], profile: String?) -> [String] {
        var arguments = ["api", "-i", path]
        for item in query {
            arguments += ["-Q", "\(item.name)=\(item.value ?? "")"]
        }
        if let profile { arguments += ["--profile", profile] }
        return arguments
    }

    /// The sign-ins the CLI knows about (`neon profile list`).
    public func profiles() async throws -> [NeonCLIProfile] {
        let output = try await ProcessRunner.run(
            executable, ["profile", "list", "--output", "json"], environment: environment, timeout: 30
        )
        guard !output.timedOut, output.status == 0 else { return [] }
        return try NeonCLIProfile.decodeList(output.stdout)
    }

    public func send(path: String, query: [URLQueryItem]) async throws -> HTTPResult {
        let arguments = Self.arguments(path: path, query: query, profile: profile)
        let output = try await ProcessRunner.run(executable, arguments, environment: environment, timeout: 60)
        if output.timedOut {
            throw NeonError.noCredentials(
                "The neon CLI did not answer within 60 seconds. Its session may have expired: run `neon login`."
            )
        }
        return try Self.parse(stdout: output.stdout, stderr: output.stderr, exitCode: output.status)
    }

    /// `neon api -i` prints `HTTP <code> <reason>`, the headers, a blank line, then the body.
    static func parse(stdout: Data, stderr: Data, exitCode: Int32) throws -> HTTPResult {
        let text = String(decoding: stdout, as: UTF8.self)
        guard text.hasPrefix("HTTP ") else {
            let detail = String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if exitCode == 0 { return HTTPResult(status: 200, body: stdout) }
            // The CLI's own text for this case is long and written for coding agents.
            if detail.contains("Not signed in") {
                throw NeonError.noCredentials(
                    "The neon CLI is not signed in. Run `neon login` in Terminal, then try again."
                )
            }
            throw NeonError.noCredentials(
                detail.isEmpty ? "The neon CLI failed (exit \(exitCode)). Try `neon login`." : "neon CLI: \(detail)"
            )
        }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let head: Substring
        let body: Substring
        if let separator = normalized.range(of: "\n\n") {
            head = normalized[..<separator.lowerBound]
            body = normalized[separator.upperBound...]
        } else {
            head = Substring(normalized)
            body = ""
        }
        let lines = head.split(separator: "\n")
        let statusParts = (lines.first ?? "").split(separator: " ")
        guard statusParts.count >= 2, let status = Int(statusParts[1]) else {
            throw NeonError.decoding("unreadable status line from the neon CLI")
        }
        var retryAfter: TimeInterval?
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].lowercased() == "retry-after" {
                retryAfter = TimeInterval(parts[1].trimmingCharacters(in: .whitespaces))
            }
        }
        return HTTPResult(status: status, body: Data(body.utf8), retryAfter: retryAfter)
    }
}

// MARK: - Finding the CLI

public enum NeonCLILocator {
    /// Finds the official `neon` binary and an environment it can run in.
    /// Apps launched from Finder get a bare PATH, so the user's shell PATH is
    /// consulted when `node` (the CLI's interpreter) is not already reachable.
    public static func locate(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        profile: String? = nil
    ) -> NeonCLITransport? {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser.path
        var directories = (environment["PATH"] ?? "").split(separator: ":").map(String.init)

        func has(_ name: String, in dirs: [String]) -> Bool {
            dirs.contains { fileManager.isExecutableFile(atPath: $0 + "/" + name) }
        }
        if !has("node", in: directories) || !has("neon", in: directories) {
            directories = shellPath + directories
        }
        directories += [
            "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin",
            "\(home)/Library/pnpm", "\(home)/.npm-global/bin", "/usr/bin", "/bin",
        ]
        var seen = Set<String>()
        directories = directories.filter { !$0.isEmpty && seen.insert($0).inserted }

        let candidates = [environment["NEON_CLI_PATH"]].compactMap { $0 } + directories.map { $0 + "/neon" }
        guard let path = candidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) else {
            return nil
        }
        var childEnvironment = environment
        childEnvironment["PATH"] = directories.joined(separator: ":")
        childEnvironment["NO_COLOR"] = "1"
        return NeonCLITransport(
            executable: URL(fileURLWithPath: path), environment: childEnvironment, profile: profile
        )
    }

    /// PATH as the user's interactive login shell sees it, resolved once.
    private static let shellPath: [String] = {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        guard FileManager.default.isExecutableFile(atPath: shell) else { return [] }
        let output = try? ProcessRunner.runSync(
            URL(fileURLWithPath: shell),
            ["-ilc", "printf '__NU_S__%s__NU_E__' \"$PATH\""],
            environment: ProcessInfo.processInfo.environment,
            timeout: 5
        )
        guard let output else { return [] }
        let text = String(decoding: output.stdout, as: UTF8.self)
        guard let start = text.range(of: "__NU_S__"), let end = text.range(of: "__NU_E__"),
              start.upperBound <= end.lowerBound else { return [] }
        return text[start.upperBound..<end.lowerBound].split(separator: ":").map(String.init)
    }()
}

// MARK: - Subprocess plumbing

struct ProcessOutput: Sendable {
    let status: Int32
    let stdout: Data
    let stderr: Data
    let timedOut: Bool
}

enum ProcessRunner {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var flag = false
        func set(_ value: Data) { lock.lock(); data = value; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
        func raise() { lock.lock(); flag = true; lock.unlock() }
        var raised: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    }

    static func run(
        _ executable: URL, _ arguments: [String], environment: [String: String], timeout: TimeInterval
    ) async throws -> ProcessOutput {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try runSync(
                        executable, arguments, environment: environment, timeout: timeout
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func runSync(
        _ executable: URL, _ arguments: [String], environment: [String: String], timeout: TimeInterval
    ) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw NeonError.network("Could not start \(executable.path): \(error.localizedDescription)")
        }

        // Drain both pipes while the process runs; a full pipe would block it.
        let stdoutBox = Box()
        let stderrBox = Box()
        let readers = DispatchGroup()
        for (pipe, box) in [(stdoutPipe, stdoutBox), (stderrPipe, stderrBox)] {
            readers.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                box.set(pipe.fileHandleForReading.readDataToEndOfFile())
                readers.leave()
            }
        }
        let timedOut = Box()
        let watchdog = DispatchWorkItem {
            if process.isRunning {
                timedOut.raise()
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        process.waitUntilExit()
        watchdog.cancel()
        _ = readers.wait(timeout: .now() + 2)
        return ProcessOutput(
            status: process.terminationStatus,
            stdout: stdoutBox.get(),
            stderr: stderrBox.get(),
            timedOut: timedOut.raised
        )
    }
}
