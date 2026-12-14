import Foundation

public enum MessageRole: String, Codable, Sendable, Hashable {
    case system
    case user
    case assistant
}

public enum AttachmentKind: String, Codable, Sendable, Hashable {
    case text
    case pdf
    case image
}

public struct ChatAttachment: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public let fileName: String
    public let kind: AttachmentKind
    public let fileSizeBytes: Int
    /// Extracted text for `.text` and `.pdf` attachments.
    public let extractedText: String?
    /// Base64-encoded image payload for `.image` attachments sent to vision models.
    public let imageBase64: String?
    /// Optional MIME type for display or export.
    public let mimeType: String?
    /// Warning emitted during extraction (e.g. scanned PDF with no text).
    public let warning: String?

    public init(
        id: UUID = UUID(),
        fileName: String,
        kind: AttachmentKind,
        fileSizeBytes: Int,
        extractedText: String? = nil,
        imageBase64: String? = nil,
        mimeType: String? = nil,
        warning: String? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.kind = kind
        self.fileSizeBytes = fileSizeBytes
        self.extractedText = extractedText
        self.imageBase64 = imageBase64
        self.mimeType = mimeType
        self.warning = warning
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(fileSizeBytes), countStyle: .file)
    }
}

public struct ChatMessage: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public let role: MessageRole
    public var content: String
    /// Optional chain-of-thought reasoning emitted by thinking-capable models.
    public var thinking: String?
    /// The Ollama model name that generated this reply (for assistant messages).
    public var modelName: String?
    public var attachments: [ChatAttachment]
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        role: MessageRole,
        content: String,
        thinking: String? = nil,
        modelName: String? = nil,
        attachments: [ChatAttachment] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.thinking = thinking
        self.modelName = modelName
        self.attachments = attachments
        self.createdAt = createdAt
    }

    /// Builds the prompt string sent to Ollama, including any extracted text/PDF attachments.
    public var promptContentForModel: String {
        let textAttachments = attachments.filter { $0.kind == .text || $0.kind == .pdf }
        guard !textAttachments.isEmpty else { return content }

        var sections: [String] = []
        for attachment in textAttachments {
            if let text = attachment.extractedText, !text.isEmpty {
                let kindLabel = attachment.kind == .pdf ? "PDF" : "File"
                sections.append("[\(kindLabel): \(attachment.fileName)]\n\(text)")
            }
        }

        if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append(content)
        }
        return sections.joined(separator: "\n\n")
    }

    /// Base64 image strings to pass in Ollama's `images` field.
    public var imagePayloadsForModel: [String] {
        attachments.compactMap { attachment in
            guard attachment.kind == .image else { return nil }
            return attachment.imageBase64
        }
    }
}

public struct ConversationSummary: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var title: String
    public var isPinned: Bool
    public var lastUsedModel: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID,
        title: String,
        isPinned: Bool = false,
        lastUsedModel: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.isPinned = isPinned
        self.lastUsedModel = lastUsedModel
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from conversation: Conversation) {
        self.id = conversation.id
        self.title = conversation.title
        self.isPinned = conversation.isPinned
        self.lastUsedModel = conversation.lastUsedModel
        self.createdAt = conversation.createdAt
        self.updatedAt = conversation.updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, title, isPinned, lastUsedModel, createdAt, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        lastUsedModel = try container.decodeIfPresent(String.self, forKey: .lastUsedModel)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }
}

public struct Conversation: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public var title: String
    public var messages: [ChatMessage]
    public var isPinned: Bool
    public var lastUsedModel: String?
    public let createdAt: Date
    public var updatedAt: Date
    /// Temporary chats live only in memory and are never written to disk.
    public var isTemporary: Bool
    /// Whether this chat inherits the global Instructions from Settings.
    public var useGlobalInstructions: Bool
    /// Optional per-chat Instructions override. When non-empty, replaces global instructions for this chat.
    public var customInstructions: String?

    public init(
        id: UUID = UUID(),
        title: String = "New Chat",
        messages: [ChatMessage] = [],
        isPinned: Bool = false,
        lastUsedModel: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        isTemporary: Bool = false,
        useGlobalInstructions: Bool = true,
        customInstructions: String? = nil
    ) {
        self.id = id
        self.title = title
        self.messages = messages
        self.isPinned = isPinned
        self.lastUsedModel = lastUsedModel
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.isTemporary = isTemporary
        self.useGlobalInstructions = useGlobalInstructions
        self.customInstructions = customInstructions
    }

    enum CodingKeys: String, CodingKey {
        case id, title, messages, isPinned, lastUsedModel, createdAt, updatedAt
        case useGlobalInstructions, customInstructions
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        messages = try container.decode([ChatMessage].self, forKey: .messages)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        lastUsedModel = try container.decodeIfPresent(String.self, forKey: .lastUsedModel)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        isTemporary = false
        useGlobalInstructions = try container.decodeIfPresent(Bool.self, forKey: .useGlobalInstructions) ?? true
        customInstructions = try container.decodeIfPresent(String.self, forKey: .customInstructions)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(messages, forKey: .messages)
        try container.encode(isPinned, forKey: .isPinned)
        try container.encodeIfPresent(lastUsedModel, forKey: .lastUsedModel)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(useGlobalInstructions, forKey: .useGlobalInstructions)
        try container.encodeIfPresent(customInstructions, forKey: .customInstructions)
    }

    /// Resolves the active system prompt for this conversation, combining per-chat overrides and global instructions.
    public func resolvedSystemPrompt(globalInstructions: String, globalEnabled: Bool) -> String? {
        if let custom = customInstructions?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        guard useGlobalInstructions && globalEnabled else { return nil }
        let global = globalInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return global.isEmpty ? nil : global
    }

    /// Generates a clean Markdown representation of the conversation for export.
    public func exportAsMarkdown() -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short

        var lines: [String] = [
            "# \(title)",
            "",
            "_Exported from Alex on \(formatter.string(from: Date()))_",
            ""
        ]

        for message in messages {
            switch message.role {
            case .user:
                lines.append("## You")
            case .assistant:
                let tag = message.modelName.map { " (`\($0)`)" } ?? ""
                lines.append("## Alex\(tag)")
            case .system:
                lines.append("## System")
            }

            if !message.attachments.isEmpty {
                let names = message.attachments.map(\.fileName).joined(separator: ", ")
                lines.append("")
                lines.append("_Attachments: \(names)_")
            }

            if let thinking = message.thinking, !thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("")
                lines.append("<details><summary>Reasoning</summary>")
                lines.append("")
                lines.append(thinking)
                lines.append("")
                lines.append("</details>")
            }

            lines.append("")
            lines.append(message.content)
            lines.append("")
            lines.append("---")
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }
}
