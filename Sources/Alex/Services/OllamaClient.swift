import Foundation

public enum OllamaClientError: LocalizedError, Sendable {
    case nonLocalEndpointBlocked(String)
    case invalidResponse
    case httpError(statusCode: Int, message: String)
    case streamError(String)

    public var errorDescription: String? {
        switch self {
        case .nonLocalEndpointBlocked(let host):
            return "Blocked non-local host '\(host)'. Alex is strictly 100% offline and only connects to localhost."
        case .invalidResponse:
            return "Received an unexpected response from local Ollama."
        case .httpError(let code, let message):
            return message.isEmpty ? "Ollama returned HTTP \(code)." : "Ollama error (\(code)): \(message)"
        case .streamError(let message):
            return message
        }
    }
}

public struct StreamDelta: Sendable {
    public let content: String
    public let thinking: String
    public let done: Bool

    public init(content: String = "", thinking: String = "", done: Bool = false) {
        self.content = content
        self.thinking = thinking
        self.done = done
    }
}

/// Strictly local-only Ollama HTTP client (`http://127.0.0.1:11434`).
public actor OllamaClient {
    public let baseURL: URL
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    public init(baseURL: URL = OllamaProcessManager.defaultBaseURL) throws {
        guard Self.isLoopbackURL(baseURL) else {
            throw OllamaClientError.nonLocalEndpointBlocked(baseURL.host ?? baseURL.absoluteString)
        }
        self.baseURL = baseURL

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 3600
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        self.session = URLSession(configuration: config)
    }

    public static func isLoopbackURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost" || host == "::1"
    }

    /// Lists all locally installed Ollama models (`GET /api/tags`).
    public func fetchModels() async throws -> [OllamaModel] {
        let url = baseURL.appendingPathComponent("api/tags")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10

        let (data, response) = try await session.data(for: request)
        try validateHTTP(response: response, data: data)

        let decoded = try decoder.decode(OllamaTagsResponse.self, from: data)
        return decoded.models
            .map { entry in
                OllamaModel(
                    name: entry.name,
                    sizeBytes: entry.size,
                    modifiedAt: entry.modifiedAt,
                    digest: entry.digest,
                    details: entry.details
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Queries `/api/show` to detect capabilities (Text, Vision, Tools, Thinking, Parameter Size).
    public func fetchCapabilities(for modelName: String, fallbackDetails: OllamaModelDetails? = nil) async throws -> ModelCapabilities {
        let url = baseURL.appendingPathComponent("api/show")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 10
        request.httpBody = try encoder.encode(OllamaShowRequest(name: modelName))

        let (data, response) = try await session.data(for: request)
        try validateHTTP(response: response, data: data)

        let decoded = try decoder.decode(OllamaShowResponse.self, from: data)
        return decoded.detectCapabilities(fallbackDetails: fallbackDetails)
    }

    /// Returns names of models currently loaded in memory (`GET /api/ps`).
    public func fetchLoadedModels() async -> Set<String> {
        let url = baseURL.appendingPathComponent("api/ps")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 5

        do {
            let (data, response) = try await session.data(for: request)
            try validateHTTP(response: response, data: data)
            let decoded = try decoder.decode(OllamaPsResponse.self, from: data)
            return Set(decoded.models.map(\.name))
        } catch {
            return []
        }
    }

    /// Streams token-by-token responses from `POST /api/chat` using chunked `Data` NDJSON framing
    /// (zero per-byte async suspensions and direct `Data` JSON decoding).
    public func streamChat(
        model: String,
        messages: [ChatMessage],
        includeImages: Bool
    ) -> AsyncThrowingStream<StreamDelta, any Error> {
        let url = baseURL.appendingPathComponent("api/chat")
        let wireMessages: [OllamaWireMessage] = messages.map { message in
            let images = includeImages ? message.imagePayloadsForModel : []
            return OllamaWireMessage(
                role: message.role.rawValue,
                content: message.promptContentForModel,
                images: images
            )
        }

        let payload = OllamaChatRequest(model: model, messages: wireMessages, stream: true)
        let session = self.session
        let encoder = self.encoder

        return AsyncThrowingStream { continuation in
            do {
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try encoder.encode(payload)

                let delegate = NDJSONStreamDelegate(continuation: continuation)
                let task = session.dataTask(with: request)
                task.delegate = delegate

                continuation.onTermination = { _ in
                    delegate.cancel()
                    task.cancel()
                }

                task.resume()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw OllamaClientError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OllamaClientError.httpError(
                statusCode: http.statusCode,
                message: Self.extractErrorMessage(from: body)
            )
        }
    }

    fileprivate static func extractErrorMessage(from body: String) -> String {
        if let data = body.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? String {
            return error
        }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Receives raw HTTP `Data` chunks from `URLSession`, splits NDJSON lines on `0x0A` (`\n`),
/// and decodes directly from `Data` without per-byte `AsyncSequence` or `String` round-trips.
private final class NDJSONStreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let continuation: AsyncThrowingStream<StreamDelta, any Error>.Continuation
    private let decoder = JSONDecoder()
    private let lock = NSLock()

    private var buffer = Data()
    private var errorBody = Data()
    private var statusCode: Int?
    private var isErrorResponse = false
    private var isFinished = false

    init(continuation: AsyncThrowingStream<StreamDelta, any Error>.Continuation) {
        self.continuation = continuation
    }

    func cancel() {
        lock.withLock {
            isFinished = true
            buffer.removeAll(keepingCapacity: false)
            errorBody.removeAll(keepingCapacity: false)
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            finish(with: OllamaClientError.invalidResponse)
            completionHandler(.cancel)
            return
        }

        lock.withLock {
            statusCode = http.statusCode
            isErrorResponse = !(200...299).contains(http.statusCode)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let shouldHandleError = lock.withLock { () -> Bool in
            if isFinished { return false }
            if isErrorResponse {
                errorBody.append(data)
                return true
            }
            buffer.append(data)
            return false
        }

        if shouldHandleError { return }
        drainCompleteLines()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                finish(with: nil)
            } else {
                finish(with: error)
            }
            return
        }

        let errorResult: (Bool, Int, String) = lock.withLock {
            if isErrorResponse {
                let text = String(data: errorBody, encoding: .utf8) ?? ""
                return (true, statusCode ?? 500, OllamaClient.extractErrorMessage(from: text))
            }
            return (false, 200, "")
        }

        if errorResult.0 {
            finish(with: OllamaClientError.httpError(statusCode: errorResult.1, message: errorResult.2))
            return
        }

        // Flush any trailing line without a final newline.
        drainCompleteLines(flushRemainder: true)
        finish(with: nil)
    }

    private func drainCompleteLines(flushRemainder: Bool = false) {
        while true {
            let lineData: Data? = lock.withLock {
                if isFinished { return nil }
                if let newlineIdx = buffer.firstIndex(of: 0x0A) {
                    let slice = Data(buffer[buffer.startIndex..<newlineIdx])
                    let next = buffer.index(after: newlineIdx)
                    buffer.removeSubrange(buffer.startIndex..<next)
                    return slice
                }
                if flushRemainder && !buffer.isEmpty {
                    let slice = buffer
                    buffer.removeAll(keepingCapacity: false)
                    return slice
                }
                return nil
            }

            guard let rawLine = lineData else { break }
            let trimmed = trimWhitespaceBytes(rawLine)
            guard !trimmed.isEmpty else { continue }

            do {
                let chunk = try decoder.decode(OllamaChatStreamChunk.self, from: trimmed)
                if let errorText = chunk.error, !errorText.isEmpty {
                    finish(with: OllamaClientError.streamError(errorText))
                    return
                }

                let content = chunk.message?.content ?? ""
                let thinking = chunk.message?.thinking ?? ""
                let done = chunk.done ?? false

                if !content.isEmpty || !thinking.isEmpty || done {
                    continuation.yield(StreamDelta(content: content, thinking: thinking, done: done))
                }
                if done {
                    finish(with: nil)
                    return
                }
            } catch {
                finish(with: error)
                return
            }
        }
    }

    private func trimWhitespaceBytes(_ data: Data) -> Data {
        var start = data.startIndex
        var end = data.endIndex
        while start < end, isASCIIWhitespace(data[start]) {
            start = data.index(after: start)
        }
        while end > start, isASCIIWhitespace(data[data.index(before: end)]) {
            end = data.index(before: end)
        }
        return data[start..<end]
    }

    private func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0D || byte == 0x0A
    }

    private func finish(with error: (any Error)?) {
        let shouldFinish = lock.withLock { () -> Bool in
            guard !isFinished else { return false }
            isFinished = true
            return true
        }
        guard shouldFinish else { return }
        if let error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
    }
}
