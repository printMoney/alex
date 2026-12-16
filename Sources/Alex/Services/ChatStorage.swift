import Foundation

private struct ChatIndexPayload: Codable, Sendable {
    let version: Int
    let fileCount: Int
    let latestModifiedTimeInterval: TimeInterval
    let summaries: [ConversationSummary]
}

/// Persists conversations locally as human-readable JSON files in `~/Alex/chats/`.
/// Maintains a compact `index.json` summary cache so startup loads in <1 ms even with hundreds of chats.
public actor ChatStorage {
    private static let indexFileName = "index.json"
    private static let indexVersion = 2

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var cachedSummariesByDir: [String: [ConversationSummary]] = [:]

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

    /// Loads lightweight metadata for the sidebar.
    /// Reads `index.json` in O(1) when its file count matches the directory, avoiding full-file JSON decoding.
    public func loadSummaries(from directoryURL: URL) throws -> [ConversationSummary] {
        try ensureDirectoryExists(at: directoryURL)

        let chatFiles = listChatFiles(in: directoryURL)
        let latestModTime = latestModificationTime(for: chatFiles)
        let indexURL = directoryURL.appendingPathComponent(Self.indexFileName, isDirectory: false)

        if let indexData = try? Data(contentsOf: indexURL),
           let payload = try? decoder.decode(ChatIndexPayload.self, from: indexData),
           payload.version == Self.indexVersion,
           payload.fileCount == chatFiles.count,
           abs(payload.latestModifiedTimeInterval - latestModTime) < 0.001 {
            let sorted = sortSummaries(payload.summaries)
            cachedSummariesByDir[directoryURL.standardizedFileURL.path] = sorted
            return sorted
        }

        // Cache miss or directory changed externally: rebuild index from chat files once.
        var summaries: [ConversationSummary] = []
        summaries.reserveCapacity(chatFiles.count)
        for fileURL in chatFiles {
            guard let data = try? Data(contentsOf: fileURL),
                  let summary = try? decoder.decode(ConversationSummary.self, from: data) else {
                continue
            }
            summaries.append(summary)
        }

        let sorted = sortSummaries(summaries)
        cachedSummariesByDir[directoryURL.standardizedFileURL.path] = sorted
        writeIndex(summaries: sorted, fileCount: chatFiles.count, latestModTime: latestModTime, to: directoryURL)
        return sorted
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

        let files = listChatFiles(in: directoryURL)
        var conversations: [Conversation] = []
        conversations.reserveCapacity(files.count)
        for fileURL in files {
            guard let data = try? Data(contentsOf: fileURL),
                  let conversation = try? decoder.decode(Conversation.self, from: data) else {
                continue
            }
            conversations.append(conversation)
        }

        return sortConversations(conversations)
    }

    /// Searches sleeping conversations on disk off the main thread without allocating lowercased file copies.
    public func searchConversationIDs(matching query: String, in directoryURL: URL) -> Set<UUID> {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }

        let files = listChatFiles(in: directoryURL)
        var matched = Set<UUID>()
        for fileURL in files {
            guard let data = try? Data(contentsOf: fileURL),
                  let text = String(data: data, encoding: .utf8),
                  text.range(of: needle, options: [.caseInsensitive]) != nil,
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

        let previousURL = existingFileURL(for: conversation.id, in: directoryURL)
        let isNewFile = (previousURL == nil)
        if let existingURL = previousURL,
           existingURL.standardizedFileURL != targetURL.standardizedFileURL {
            try? fileManager.removeItem(at: existingURL)
        }

        try data.write(to: targetURL, options: [.atomic])
        updateIndexOnSave(summary: ConversationSummary(from: conversation), isNewFile: isNewFile, in: directoryURL)
    }

    public func delete(conversationID: UUID, from directoryURL: URL) throws {
        guard let fileURL = existingFileURL(for: conversationID, in: directoryURL) else { return }
        try fileManager.removeItem(at: fileURL)
        updateIndexOnDelete(conversationID: conversationID, in: directoryURL)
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

    // MARK: - Private Helpers

    private func listChatFiles(in directoryURL: URL) -> [URL] {
        guard let files = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return files.filter { url in
            url.pathExtension.lowercased() == "json" && url.lastPathComponent.lowercased() != Self.indexFileName
        }
    }

    private func latestModificationTime(for files: [URL]) -> TimeInterval {
        var latest: TimeInterval = 0
        for url in files {
            if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
               let date = values.contentModificationDate {
                latest = max(latest, date.timeIntervalSinceReferenceDate)
            }
        }
        return latest
    }

    private func updateIndexOnSave(summary: ConversationSummary, isNewFile: Bool, in directoryURL: URL) {
        let dirKey = directoryURL.standardizedFileURL.path
        let current = cachedSummariesByDir[dirKey] ?? loadIndexSummariesIfPresent(in: directoryURL)

        if var list = current {
            if let idx = list.firstIndex(where: { $0.id == summary.id }) {
                list[idx] = summary
            } else {
                list.insert(summary, at: 0)
            }
            let sorted = sortSummaries(list)
            cachedSummariesByDir[dirKey] = sorted
            let chatFiles = listChatFiles(in: directoryURL)
            let fileCount = isNewFile ? max(sorted.count, chatFiles.count) : chatFiles.count
            writeIndex(
                summaries: sorted,
                fileCount: fileCount,
                latestModTime: latestModificationTime(for: chatFiles),
                to: directoryURL
            )
        } else {
            _ = try? loadSummaries(from: directoryURL)
        }
    }

    private func updateIndexOnDelete(conversationID: UUID, in directoryURL: URL) {
        let dirKey = directoryURL.standardizedFileURL.path
        if var list = cachedSummariesByDir[dirKey] ?? loadIndexSummariesIfPresent(in: directoryURL) {
            list.removeAll { $0.id == conversationID }
            cachedSummariesByDir[dirKey] = list
            let chatFiles = listChatFiles(in: directoryURL)
            writeIndex(
                summaries: list,
                fileCount: chatFiles.count,
                latestModTime: latestModificationTime(for: chatFiles),
                to: directoryURL
            )
        }
    }

    private func loadIndexSummariesIfPresent(in directoryURL: URL) -> [ConversationSummary]? {
        let indexURL = directoryURL.appendingPathComponent(Self.indexFileName, isDirectory: false)
        guard let data = try? Data(contentsOf: indexURL),
              let payload = try? decoder.decode(ChatIndexPayload.self, from: data),
              payload.version == Self.indexVersion else {
            return nil
        }
        return payload.summaries
    }

    private func writeIndex(summaries: [ConversationSummary], fileCount: Int, latestModTime: TimeInterval, to directoryURL: URL) {
        let indexURL = directoryURL.appendingPathComponent(Self.indexFileName, isDirectory: false)
        let payload = ChatIndexPayload(
            version: Self.indexVersion,
            fileCount: fileCount,
            latestModifiedTimeInterval: latestModTime,
            summaries: summaries
        )
        if let data = try? encoder.encode(payload) {
            try? data.write(to: indexURL, options: [.atomic])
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
        for url in listChatFiles(in: directoryURL) {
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
