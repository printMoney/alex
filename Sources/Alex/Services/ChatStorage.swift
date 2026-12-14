import Foundation

/// Persists conversations locally as human-readable JSON files in `~/Alex/chats/`.
/// Runs all disk I/O off the main thread and lazy-loads full chat payloads so inactive chats stay asleep.
public actor ChatStorage {
    private let fileManager = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func ensureDirectoryExists(at directoryURL: URL) throws {
        if !fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
    }

    /// Loads only lightweight metadata (title, pin, model, timestamps) for the sidebar.
    /// Heavy message history and base64 attachments remain asleep on disk until opened.
    public func loadSummaries(from directoryURL: URL) throws -> [ConversationSummary] {
        try ensureDirectoryExists(at: directoryURL)

        let files = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension.lowercased() == "json" }

        var summaries: [ConversationSummary] = []
        summaries.reserveCapacity(files.count)

        for fileURL in files {
            guard let data = try? Data(contentsOf: fileURL),
                  let summary = try? decoder.decode(ConversationSummary.self, from: data) else {
                continue
            }
            summaries.append(summary)
        }

        return sortSummaries(summaries)
    }

    /// Wakes a single sleeping conversation from disk on demand.
    public func loadConversation(id: UUID, from directoryURL: URL) throws -> Conversation? {
        guard let fileURL = existingFileURL(for: id, in: directoryURL) else { return nil }
        let data = try Data(contentsOf: fileURL)
        return try decoder.decode(Conversation.self, from: data)
    }

    /// Loads all full conversations (used for tests or bulk export).
    public func loadAllConversations(from directoryURL: URL) throws -> [Conversation] {
        try ensureDirectoryExists(at: directoryURL)

        let files = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ).filter { $0.pathExtension.lowercased() == "json" }

        var conversations: [Conversation] = []
        for fileURL in files {
            guard let data = try? Data(contentsOf: fileURL),
                  let conversation = try? decoder.decode(Conversation.self, from: data) else {
                continue
            }
            conversations.append(conversation)
        }

        return sortConversations(conversations)
    }

    /// Searches sleeping conversations on disk off the main thread without pinning them in RAM.
    public func searchConversationIDs(matching query: String, in directoryURL: URL) -> Set<UUID> {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }

        guard let files = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var matched = Set<UUID>()
        for fileURL in files where fileURL.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: fileURL),
                  let text = String(data: data, encoding: .utf8),
                  text.lowercased().contains(needle),
                  let summary = try? decoder.decode(ConversationSummary.self, from: data) else {
                continue
            }
            matched.insert(summary.id)
        }
        return matched
    }

    public func save(_ conversation: Conversation, to directoryURL: URL) throws {
        // Temporary chats are never saved to disk.
        guard !conversation.isTemporary else { return }

        try ensureDirectoryExists(at: directoryURL)

        let targetURL = fileURL(for: conversation, in: directoryURL)
        let data = try encoder.encode(conversation)

        if let existingURL = existingFileURL(for: conversation.id, in: directoryURL),
           existingURL.standardizedFileURL != targetURL.standardizedFileURL {
            try? fileManager.removeItem(at: existingURL)
        }

        try data.write(to: targetURL, options: [.atomic])
    }

    public func delete(conversationID: UUID, from directoryURL: URL) throws {
        guard let fileURL = existingFileURL(for: conversationID, in: directoryURL) else { return }
        try fileManager.removeItem(at: fileURL)
    }

    public func importConversation(from sourceURL: URL, into directoryURL: URL) throws -> Conversation {
        let data = try Data(contentsOf: sourceURL)
        var conversation = try decoder.decode(Conversation.self, from: data)
        conversation.isTemporary = false
        try save(conversation, to: directoryURL)
        return conversation
    }

    public func exportMarkdown(_ conversation: Conversation, to destinationURL: URL) throws {
        let markdown = conversation.exportAsMarkdown()
        try markdown.write(to: destinationURL, atomically: true, encoding: .utf8)
    }

    public func sortSummaries(_ list: [ConversationSummary]) -> [ConversationSummary] {
        list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    public func sortConversations(_ list: [Conversation]) -> [Conversation] {
        list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func fileURL(for conversation: Conversation, in directoryURL: URL) -> URL {
        let slug = sanitizeFilename(conversation.title)
        let shortID = conversation.id.uuidString.prefix(8).lowercased()
        return directoryURL.appendingPathComponent("\(slug)-\(shortID).json")
    }

    private func existingFileURL(for id: UUID, in directoryURL: URL) -> URL? {
        let shortID = id.uuidString.prefix(8).lowercased()
        let fullID = id.uuidString.lowercased()
        guard let files = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for url in files where url.pathExtension.lowercased() == "json" {
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            if name.hasSuffix("-\(shortID)") || name == fullID {
                return url
            }
        }
        return nil
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let filtered = trimmed.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(filtered)
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "--+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            .lowercased()

        let prefix = String(collapsed.prefix(40))
        return prefix.isEmpty ? "chat" : prefix
    }
}
