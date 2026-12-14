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

    /// Streams token-by-token responses from `POST /api/chat`.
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
        let decoder = self.decoder

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = try encoder.encode(payload)

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw OllamaClientError.invalidResponse
                    }

                    if !(200...299).contains(http.statusCode) {
                        var errorBody = ""
                        for try await line in bytes.lines {
                            errorBody += line
                        }
                        let parsed = Self.extractErrorMessage(from: errorBody)
                        throw OllamaClientError.httpError(statusCode: http.statusCode, message: parsed)
                    }

                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, let lineData = trimmed.data(using: .utf8) else { continue }

                        let chunk = try decoder.decode(OllamaChatStreamChunk.self, from: lineData)
                        if let errorText = chunk.error, !errorText.isEmpty {
                            throw OllamaClientError.streamError(errorText)
                        }

                        let content = chunk.message?.content ?? ""
                        let thinking = chunk.message?.thinking ?? ""
                        let done = chunk.done ?? false

                        if !content.isEmpty || !thinking.isEmpty || done {
                            continuation.yield(StreamDelta(content: content, thinking: thinking, done: done))
                        }
                        if done {
                            break
                        }
                    }

                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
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

    private static func extractErrorMessage(from body: String) -> String {
        if let data = body.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? String {
            return error
        }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
