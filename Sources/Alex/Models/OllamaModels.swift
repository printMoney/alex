import Foundation

public struct ModelCapabilities: Codable, Sendable, Hashable {
    public let supportsText: Bool
    public let supportsVision: Bool
    public let supportsTools: Bool
    public let supportsThinking: Bool
    public let parameterSize: String?
    public let quantization: String?
    public let family: String?
    public let contextLength: Int?

    public init(
        supportsText: Bool = true,
        supportsVision: Bool = false,
        supportsTools: Bool = false,
        supportsThinking: Bool = false,
        parameterSize: String? = nil,
        quantization: String? = nil,
        family: String? = nil,
        contextLength: Int? = nil
    ) {
        self.supportsText = supportsText
        self.supportsVision = supportsVision
        self.supportsTools = supportsTools
        self.supportsThinking = supportsThinking
        self.parameterSize = parameterSize
        self.quantization = quantization
        self.family = family
        self.contextLength = contextLength
    }

    public static let basicText = ModelCapabilities()
}

public struct OllamaModel: Identifiable, Sendable, Hashable {
    public var id: String { name }
    public let name: String
    public let sizeBytes: Int64
    public let modifiedAt: String?
    public let digest: String?
    public let details: OllamaModelDetails?
    public var capabilities: ModelCapabilities

    public init(
        name: String,
        sizeBytes: Int64,
        modifiedAt: String? = nil,
        digest: String? = nil,
        details: OllamaModelDetails? = nil,
        capabilities: ModelCapabilities? = nil
    ) {
        self.name = name
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.digest = digest
        self.details = details
        self.capabilities = capabilities ?? ModelCapabilities(
            supportsText: true,
            supportsVision: false,
            supportsTools: false,
            supportsThinking: false,
            parameterSize: details?.parameterSize,
            quantization: details?.quantizationLevel,
            family: details?.family
        )
    }

    public var displayName: String {
        name.hasSuffix(":latest") ? String(name.dropLast(":latest".count)) : name
    }

    public var formattedDiskSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

public struct OllamaModelDetails: Codable, Sendable, Hashable {
    public let format: String?
    public let family: String?
    public let families: [String]?
    public let parameterSize: String?
    public let quantizationLevel: String?

    enum CodingKeys: String, CodingKey {
        case format, family, families
        case parameterSize = "parameter_size"
        case quantizationLevel = "quantization_level"
    }

    public init(
        format: String? = nil,
        family: String? = nil,
        families: [String]? = nil,
        parameterSize: String? = nil,
        quantizationLevel: String? = nil
    ) {
        self.format = format
        self.family = family
        self.families = families
        self.parameterSize = parameterSize
        self.quantizationLevel = quantizationLevel
    }
}

// MARK: - Ollama API DTOs

public struct OllamaTagsResponse: Codable, Sendable {
    public let models: [OllamaTagEntry]
}

public struct OllamaTagEntry: Codable, Sendable {
    public let name: String
    public let size: Int64
    public let modifiedAt: String?
    public let digest: String?
    public let details: OllamaModelDetails?

    enum CodingKeys: String, CodingKey {
        case name, size, digest, details
        case modifiedAt = "modified_at"
    }
}

public struct OllamaShowRequest: Codable, Sendable {
    public let name: String

    public init(name: String) {
        self.name = name
    }
}

public struct OllamaShowResponse: Codable, Sendable {
    public let template: String?
    public let details: OllamaModelDetails?
    public let capabilities: [String]?
    public let modelInfo: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case template, details, capabilities
        case modelInfo = "model_info"
    }

    /// Parses Ollama's `/api/show` payload into clean UI capability flags.
    public func detectCapabilities(fallbackDetails: OllamaModelDetails? = nil) -> ModelCapabilities {
        let caps = Set((capabilities ?? []).map { $0.lowercased() })
        let resolvedDetails = details ?? fallbackDetails
        let infoKeys = (modelInfo?.keys.map { $0.lowercased() }) ?? []

        let hasVisionFromCaps = caps.contains("vision")
        let hasVisionFromInfo = infoKeys.contains { key in
            key.contains("vision") || key.contains("mmproj") || key.contains("projector") || key.contains("image_size")
        }
        let hasVisionFromFamilies = (resolvedDetails?.families ?? []).contains { fam in
            let lower = fam.lowercased()
            return lower.contains("clip") || lower.contains("mllama") || lower.contains("vision")
        }

        let hasToolsFromCaps = caps.contains("tools")
        let hasToolsFromTemplate = (template ?? "").contains(".Tools")

        let hasThinkingFromCaps = caps.contains("thinking")

        let contextLength: Int? = modelInfo?.first(where: { key, _ in
            key.lowercased().hasSuffix(".context_length")
        })?.value.intValue

        return ModelCapabilities(
            supportsText: caps.isEmpty || caps.contains("completion") || caps.contains("text") || true,
            supportsVision: hasVisionFromCaps || hasVisionFromInfo || hasVisionFromFamilies,
            supportsTools: hasToolsFromCaps || hasToolsFromTemplate,
            supportsThinking: hasThinkingFromCaps,
            parameterSize: resolvedDetails?.parameterSize,
            quantization: resolvedDetails?.quantizationLevel,
            family: resolvedDetails?.family,
            contextLength: contextLength
        )
    }
}

public struct OllamaPsResponse: Codable, Sendable {
    public let models: [OllamaRunningModel]
}

public struct OllamaRunningModel: Codable, Sendable {
    public let name: String
}

public struct OllamaChatRequest: Codable, Sendable {
    public let model: String
    public let messages: [OllamaWireMessage]
    public let stream: Bool

    public init(model: String, messages: [OllamaWireMessage], stream: Bool = true) {
        self.model = model
        self.messages = messages
        self.stream = stream
    }
}

public struct OllamaWireMessage: Codable, Sendable {
    public let role: String
    public let content: String
    public let images: [String]?

    public init(role: String, content: String, images: [String]? = nil) {
        self.role = role
        self.content = content
        self.images = (images?.isEmpty == false) ? images : nil
    }
}

public struct OllamaChatStreamChunk: Codable, Sendable {
    public let model: String?
    public let message: OllamaStreamMessage?
    public let done: Bool?
    public let error: String?
}

public struct OllamaStreamMessage: Codable, Sendable {
    public let role: String?
    public let content: String?
    public let thinking: String?
}

/// Minimal type-erased JSON value for reading dynamic keys from Ollama's `model_info`.
public enum JSONValue: Codable, Sendable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public var intValue: Int? {
        switch self {
        case .int(let value): return value
        case .double(let value): return Int(value)
        default: return nil
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let int = try? container.decode(Int.self) {
            self = .int(int)
        } else if let double = try? container.decode(Double.self) {
            self = .double(double)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([JSONValue].self) {
            self = .array(array)
        } else if let object = try? container.decode([String: JSONValue].self) {
            self = .object(object)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let v): try container.encode(v)
        case .int(let v): try container.encode(v)
        case .double(let v): try container.encode(v)
        case .bool(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        case .null: try container.encodeNil()
        }
    }
}
