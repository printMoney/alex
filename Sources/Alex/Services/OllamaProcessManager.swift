import Foundation

public enum OllamaEngineStatus: Sendable, Equatable {
    case checking
    case starting
    case running(managedByAlex: Bool)
    case notInstalled
    case error(String)

    public var isHealthy: Bool {
        if case .running = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .checking:
            return "Checking Ollama…"
        case .starting:
            return "Starting Ollama…"
        case .running(let managed):
            return managed ? "Ollama Ready (Managed)" : "Ollama Ready"
        case .notInstalled:
            return "Ollama Not Installed"
        case .error:
            return "Ollama Offline"
        }
    }
}

/// Manages silent local lifecycle of `ollama serve` with zero terminal windows.
public final class OllamaProcessManager: @unchecked Sendable {
    public static let defaultBaseURL = URL(string: "http://127.0.0.1:11434")!

    private let lock = NSLock()
    private var managedProcess: Process?
    private let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL = OllamaProcessManager.defaultBaseURL) {
        self.baseURL = baseURL
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.0
        config.timeoutIntervalForResource = 3.0
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    deinit {
        shutdownSync()
    }

    public var isManagingProcess: Bool {
        lock.withLock {
            managedProcess?.isRunning == true
        }
    }

    /// Locates the `ollama` binary in standard Apple Silicon / macOS installation paths.
    public func findOllamaBinary() -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path

        var candidates: [String] = [
            "/opt/homebrew/bin/ollama",
            "/usr/local/bin/ollama",
            "/Applications/Ollama.app/Contents/Resources/ollama",
            "\(home)/Applications/Ollama.app/Contents/Resources/ollama",
            "/usr/bin/ollama",
            "\(home)/.local/bin/ollama"
        ]

        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/ollama"
                if !candidates.contains(candidate) {
                    candidates.append(candidate)
                }
            }
        }

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }

        return nil
    }

    /// Checks whether the local Ollama HTTP daemon is responding on `127.0.0.1:11434`.
    public func isServerResponding() async -> Bool {
        let url = baseURL.appendingPathComponent("api/tags")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 2.0

        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                return (200...299).contains(http.statusCode)
            }
            return false
        } catch {
            return false
        }
    }

    /// Ensures Ollama is running: connects to an existing instance or starts `ollama serve` silently.
    public func ensureRunning(onStateChange: (@Sendable (OllamaEngineStatus) -> Void)? = nil) async -> OllamaEngineStatus {
        onStateChange?(.checking)

        if await isServerResponding() {
            let status: OllamaEngineStatus = .running(managedByAlex: isManagingProcess)
            onStateChange?(status)
            return status
        }

        guard let binaryURL = findOllamaBinary() else {
            onStateChange?(.notInstalled)
            return .notInstalled
        }

        onStateChange?(.starting)

        do {
            try startSilentProcess(binaryURL: binaryURL)
        } catch {
            let status: OllamaEngineStatus = .error("Could not launch Ollama: \(error.localizedDescription)")
            onStateChange?(status)
            return status
        }

        // Poll up to ~8 seconds for `ollama serve` to bind 127.0.0.1:11434.
        for _ in 0..<32 {
            if await isServerResponding() {
                let status: OllamaEngineStatus = .running(managedByAlex: true)
                onStateChange?(status)
                return status
            }

            if !isManagingProcess {
                // Process exited early — check once more in case another instance grabbed the port.
                if await isServerResponding() {
                    let status: OllamaEngineStatus = .running(managedByAlex: false)
                    onStateChange?(status)
                    return status
                }
                let status: OllamaEngineStatus = .error("Ollama stopped unexpectedly during startup.")
                onStateChange?(status)
                return status
            }

            try? await Task.sleep(for: .milliseconds(250))
        }

        let status: OllamaEngineStatus = .error("Timed out waiting for Ollama at \(baseURL.absoluteString).")
        onStateChange?(status)
        return status
    }

    /// Restarts Ollama if Alex launched it, or re-checks connectivity.
    public func restartOrReconnect(onStateChange: (@Sendable (OllamaEngineStatus) -> Void)? = nil) async -> OllamaEngineStatus {
        shutdownSync()
        try? await Task.sleep(for: .milliseconds(200))
        return await ensureRunning(onStateChange: onStateChange)
    }

    /// Terminates ONLY the background `ollama serve` process started by Alex.
    public func shutdownSync() {
        let processToStop: Process? = lock.withLock {
            let current = managedProcess
            managedProcess = nil
            return current
        }

        guard let process = processToStop, process.isRunning else { return }

        process.terminate()
        let deadline = Date().addingTimeInterval(2.0)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }

    private func startSilentProcess(binaryURL: URL) throws {
        try lock.withLock {
            if let existing = managedProcess, existing.isRunning {
                return
            }

            let process = Process()
            process.executableURL = binaryURL
            process.arguments = ["serve"]

            var env = ProcessInfo.processInfo.environment
            env["OLLAMA_HOST"] = "127.0.0.1:11434"
            process.environment = env

            // Route all stdio to /dev/null so zero terminal windows or console clutter appear.
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice

            try process.run()
            managedProcess = process
        }
    }
}
