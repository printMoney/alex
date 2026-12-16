import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Isolated observable buffer for a single actively streaming assistant reply.
/// Keeps completed messages completely static at 120 Hz while new tokens arrive.
@MainActor
@Observable
public final class StreamingSession: Identifiable {
    public nonisolated var id: UUID { conversationID }
    public let conversationID: UUID
    public let messageID: UUID
    public let modelName: String
    public var content: String = ""
    public var thinking: String = ""
    public var isSwitchingModel: Bool
    public var switchingModelTarget: String?
    /// Pre-parsed incremental Markdown segments updated in O(1) per flushed line.
    public private(set) var renderedSegments: [MarkdownSegment] = []
    /// O(1) monotonic counter so scroll observers never call String.count (O(N)).
    public private(set) var contentRevision: Int = 0
    @ObservationIgnored private var markdownParser = IncrementalMarkdownParser()

    public init(
        conversationID: UUID,
        messageID: UUID = UUID(),
        modelName: String,
        isSwitchingModel: Bool,
        switchingModelTarget: String?
    ) {
        self.conversationID = conversationID
        self.messageID = messageID
        self.modelName = modelName
        self.isSwitchingModel = isSwitchingModel
        self.switchingModelTarget = switchingModelTarget
    }

    public func appendContent(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        content += chunk
        markdownParser.append(chunk)
        renderedSegments = markdownParser.snapshot()
        contentRevision &+= 1
    }
}

@MainActor
@Observable
public final class ChatViewModel {
    // MARK: - Dependencies
    public let settings: AppSettings
    public let processManager: OllamaProcessManager
    private let storage: ChatStorage
    private let client: OllamaClient

    // MARK: - Engine & Model State
    public var engineStatus: OllamaEngineStatus = .checking
    public var models: [OllamaModel] = []
    public var selectedModelName: String = ""
    public var loadedModelNames: Set<String> = []
    public var isRefreshingModels: Bool = false
    public var showOllamaGuide: Bool = false

    // MARK: - Lightweight Sidebar Summaries (Inactive Chats Stay Asleep on Disk)
    public var summaries: [ConversationSummary] = []
    public var activeConversation: Conversation = Conversation(title: "New Chat", isTemporary: false)
    public var searchQuery: String = "" {
        didSet { scheduleDiskSearch() }
    }
    private var diskMatchedIDs: Set<UUID> = []
    private var searchTask: Task<Void, Never>?

    // MARK: - Isolated Active Streams & Background Generation State
    public var activeStreams: [UUID: StreamingSession] = [:]
    private var inFlightConversations: [UUID: Conversation] = [:]
    private var streamingTasks: [UUID: Task<Void, Never>] = [:]

    // MARK: - Composer State
    public var draftText: String = ""
    public var pendingAttachments: [ChatAttachment] = []
    public var statusError: String?

    // MARK: - Editing State
    public var editingMessageID: UUID?
    public var editingDraftText: String = ""

    private var hasStarted = false

    public init(
        settings: AppSettings = AppSettings(),
        processManager: OllamaProcessManager = OllamaProcessManager(),
        storage: ChatStorage = ChatStorage()
    ) {
        self.settings = settings
        self.processManager = processManager
        self.storage = storage
        self.client = try! OllamaClient(baseURL: OllamaProcessManager.defaultBaseURL)
    }

    // MARK: - Computed Properties

    public var activeStream: StreamingSession? {
        activeStreams[activeConversation.id]
    }

    public var isStreaming: Bool {
        activeStream != nil
    }

    public var isSwitchingModel: Bool {
        activeStream?.isSwitchingModel == true
    }

    public var switchingModelTarget: String? {
        activeStream?.switchingModelTarget
    }

    public var hasAnyWorkingChat: Bool {
        !activeStreams.isEmpty
    }

    public func isConversationWorking(_ id: UUID) -> Bool {
        activeStreams[id] != nil
    }

    public var selectedModel: OllamaModel? {
        models.first { $0.name == selectedModelName }
    }

    public var selectedCapabilities: ModelCapabilities {
        selectedModel?.capabilities ?? .basicText
    }

    public var firstVisionCapableModel: OllamaModel? {
        models.first { $0.capabilities.supportsVision }
    }

    public var currentAttachmentIssues: [AttachmentCompatibilityIssue] {
        guard !pendingAttachments.isEmpty else { return [] }
        let label = selectedModel?.displayName ?? (selectedModelName.isEmpty ? "Current model" : selectedModelName)
        return AttachmentProcessor.compatibilityIssues(
            attachments: pendingAttachments,
            capabilities: selectedCapabilities,
            modelName: label
        )
    }

    public var hasBlockingVisionMismatch: Bool {
        currentAttachmentIssues.contains { $0.blocksVisionPayload }
    }

    public var filteredSummaries: [ConversationSummary] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return summaries }
        return summaries.filter { summary in
            summary.title.lowercased().contains(query) || diskMatchedIDs.contains(summary.id)
        }
    }

    public var pinnedSummaries: [ConversationSummary] {
        filteredSummaries.filter(\.isPinned)
    }

    public var unpinnedSummaries: [ConversationSummary] {
        filteredSummaries.filter { !$0.isPinned }
    }

    public var canSendMessage: Bool {
        let hasText = !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasAttachments = !pendingAttachments.isEmpty
        return (hasText || hasAttachments)
            && !isStreaming
            && engineStatus.isHealthy
            && !selectedModelName.isEmpty
            && !hasBlockingVisionMismatch
    }

    public var lastUserMessageID: UUID? {
        activeConversation.messages.last(where: { $0.role == .user })?.id
    }

    public var lastAssistantMessageID: UUID? {
        activeConversation.messages.last(where: { $0.role == .assistant })?.id
    }

    public var activeSystemPrompt: String? {
        activeConversation.resolvedSystemPrompt(
            globalInstructions: settings.globalInstructions,
            globalEnabled: settings.useGlobalInstructions
        )
    }

    public var hasActiveInstructions: Bool {
        activeSystemPrompt != nil
    }

    public var hasCustomChatInstructions: Bool {
        guard let text = activeConversation.customInstructions else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Lifecycle

    public func startIfNeeded() async {
        guard !hasStarted else { return }
        hasStarted = true

        await loadSavedSummaries()
        await connectToOllama()
    }

    public func shutdown() {
        searchTask?.cancel()
        for task in streamingTasks.values {
            task.cancel()
        }
        streamingTasks.removeAll()
        activeStreams.removeAll()
        inFlightConversations.removeAll()
        processManager.shutdownSync()
    }

    public func connectToOllama() async {
        statusError = nil
        let status = await processManager.ensureRunning { [weak self] newStatus in
            Task { @MainActor in
                self?.engineStatus = newStatus
            }
        }
        engineStatus = status

        switch status {
        case .running:
            showOllamaGuide = false
            await refreshModels()
        case .notInstalled:
            showOllamaGuide = true
        case .error(let msg):
            statusError = msg
        default:
            break
        }
    }

    public func restartOllama() async {
        stopAllGenerations()
        statusError = nil
        let status = await processManager.restartOrReconnect { [weak self] newStatus in
            Task { @MainActor in
                self?.engineStatus = newStatus
            }
        }
        engineStatus = status
        if status.isHealthy {
            showOllamaGuide = false
            await refreshModels()
        } else if status == .notInstalled {
            showOllamaGuide = true
        }
    }

    // MARK: - Models & Capabilities

    public func refreshModels() async {
        guard engineStatus.isHealthy else { return }
        isRefreshingModels = true
        defer { isRefreshingModels = false }

        do {
            var fetched = try await client.fetchModels()
            loadedModelNames = await client.fetchLoadedModels()

            await withTaskGroup(of: (Int, ModelCapabilities?).self) { group in
                for (index, model) in fetched.enumerated() {
                    let details = model.details
                    group.addTask { [client] in
                        let caps = try? await client.fetchCapabilities(for: model.name, fallbackDetails: details)
                        return (index, caps)
                    }
                }

                for await (index, caps) in group {
                    if let caps {
                        fetched[index].capabilities = caps
                    }
                }
            }

            models = fetched

            if selectedModelName.isEmpty || !models.contains(where: { $0.name == selectedModelName }) {
                if !settings.defaultModelName.isEmpty,
                   models.contains(where: { $0.name == settings.defaultModelName }) {
                    selectedModelName = settings.defaultModelName
                } else if let first = models.first {
                    selectedModelName = first.name
                }
            }
        } catch {
            statusError = error.localizedDescription
        }
    }

    public func selectModel(_ modelName: String) {
        guard selectedModelName != modelName else { return }
        selectedModelName = modelName
        activeConversation.lastUsedModel = modelName

        Task {
            if let index = models.firstIndex(where: { $0.name == modelName }) {
                let details = models[index].details
                if let caps = try? await client.fetchCapabilities(for: modelName, fallbackDetails: details) {
                    models[index].capabilities = caps
                }
            }
            loadedModelNames = await client.fetchLoadedModels()
        }
    }

    // MARK: - Conversations & True Sleep Storage

    public func loadSavedSummaries() async {
        do {
            let dir = settings.chatsDirectoryURL
            try await storage.ensureDirectoryExists(at: dir)
            summaries = try await storage.loadSummaries(from: dir)
        } catch {
            statusError = "Could not load chats folder: \(error.localizedDescription)"
        }
    }

    public func loadSavedConversations() {
        Task { await loadSavedSummaries() }
    }

    public func createNewChat(temporary: Bool = false) {
        // Switching to a new chat lets any working chat finish cleanly in the background.
        editingMessageID = nil
        pendingAttachments = []
        draftText = ""
        statusError = nil
        activeConversation = Conversation(
            title: temporary ? "Temporary Chat" : "New Chat",
            lastUsedModel: selectedModelName.isEmpty ? nil : selectedModelName,
            isTemporary: temporary
        )
    }

    public func toggleTemporaryChat() {
        if activeConversation.isTemporary {
            createNewChat(temporary: false)
        } else if activeConversation.messages.isEmpty && !isStreaming {
            activeConversation.isTemporary = true
            activeConversation.title = "Temporary Chat"
        } else {
            createNewChat(temporary: true)
        }
    }

    /// Wakes a sleeping conversation from disk (or reconnects to an in-flight background stream).
    /// Does NOT cancel background generation on other chats.
    public func selectConversation(id: UUID) {
        guard activeConversation.id != id else { return }
        editingMessageID = nil
        pendingAttachments = []
        statusError = nil

        // If this chat is currently generating in the background, rejoin it live immediately.
        if let liveConvo = inFlightConversations[id] {
            activeConversation = liveConvo
            syncSelectedModelFromActiveConversation()
            return
        }

        let dir = settings.chatsDirectoryURL
        Task {
            do {
                if let loaded = try await storage.loadConversation(id: id, from: dir) {
                    // Check if a background stream started while loading.
                    if let liveConvo = inFlightConversations[id] {
                        activeConversation = liveConvo
                    } else {
                        activeConversation = loaded
                    }
                    syncSelectedModelFromActiveConversation()
                }
            } catch {
                statusError = "Could not open chat: \(error.localizedDescription)"
            }
        }
    }

    public func renameConversation(id: UUID, newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if activeConversation.id == id {
            activeConversation.title = trimmed
            activeConversation.updatedAt = Date()
            if inFlightConversations[id] != nil {
                inFlightConversations[id] = activeConversation
            }
            persistConversationInBackground(activeConversation)
            return
        }

        if var live = inFlightConversations[id] {
            live.title = trimmed
            live.updatedAt = Date()
            inFlightConversations[id] = live
            persistConversationInBackground(live)
            return
        }

        let dir = settings.chatsDirectoryURL
        Task {
            if var convo = try? await storage.loadConversation(id: id, from: dir) {
                convo.title = trimmed
                convo.updatedAt = Date()
                try? await storage.save(convo, to: dir)
                upsertSummary(from: convo)
            }
        }
    }

    public func togglePin(id: UUID) {
        if activeConversation.id == id {
            activeConversation.isPinned.toggle()
            if inFlightConversations[id] != nil {
                inFlightConversations[id] = activeConversation
            }
            persistConversationInBackground(activeConversation)
            return
        }

        if var live = inFlightConversations[id] {
            live.isPinned.toggle()
            inFlightConversations[id] = live
            persistConversationInBackground(live)
            return
        }

        let dir = settings.chatsDirectoryURL
        Task {
            if var convo = try? await storage.loadConversation(id: id, from: dir) {
                convo.isPinned.toggle()
                try? await storage.save(convo, to: dir)
                upsertSummary(from: convo)
            }
        }
    }

    public func deleteConversation(id: UUID) {
        stopGenerating(for: id)
        if activeConversation.id == id {
            createNewChat(temporary: false)
        }
        summaries.removeAll { $0.id == id }
        inFlightConversations.removeValue(forKey: id)
        let dir = settings.chatsDirectoryURL
        Task {
            try? await storage.delete(conversationID: id, from: dir)
        }
    }

    public func changeChatsDirectory(to newURL: URL) {
        settings.chatsDirectoryURL = newURL
        Task {
            await loadSavedSummaries()
            if !activeConversation.isTemporary,
               !summaries.contains(where: { $0.id == activeConversation.id }) {
                createNewChat(temporary: false)
            }
        }
    }

    public func openChatsFolderInFinder() {
        let dir = settings.chatsDirectoryURL
        Task {
            try? await storage.ensureDirectoryExists(at: dir)
            NSWorkspace.shared.open(dir)
        }
    }

    public func revealInstructionsFileInFinder() {
        let fileURL = settings.instructionsFileURL
        let dirURL = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? settings.globalInstructions.write(to: fileURL, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    public func updateActiveChatInstructions(useGlobal: Bool, customText: String?) {
        activeConversation.useGlobalInstructions = useGlobal
        let trimmed = customText?.trimmingCharacters(in: .whitespacesAndNewlines)
        activeConversation.customInstructions = (trimmed?.isEmpty == false) ? trimmed : nil
        activeConversation.updatedAt = Date()
        if inFlightConversations[activeConversation.id] != nil {
            inFlightConversations[activeConversation.id] = activeConversation
        }
        persistConversationInBackground(activeConversation)
    }

    public func exportConversationAsMarkdown(id: UUID) {
        let dir = settings.chatsDirectoryURL
        Task {
            let convo: Conversation?
            if activeConversation.id == id {
                convo = activeConversation
            } else if let live = inFlightConversations[id] {
                convo = live
            } else {
                convo = try? await storage.loadConversation(id: id, from: dir)
            }
            if let convo {
                exportConversationAsMarkdown(convo)
            }
        }
    }

    public func exportConversationAsMarkdown(_ conversation: Conversation) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        let safeTitle = conversation.title
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = "\(safeTitle.isEmpty ? "Alex-Chat" : safeTitle).md"

        if panel.runModal() == .OK, let url = panel.url {
            Task {
                do {
                    try await storage.exportMarkdown(conversation, to: url)
                } catch {
                    statusError = "Export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    public func importConversationFromJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            let dir = settings.chatsDirectoryURL
            Task {
                do {
                    let imported = try await storage.importConversation(from: url, into: dir)
                    await loadSavedSummaries()
                    activeConversation = imported
                } catch {
                    statusError = "Import failed: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Attachments

    public func presentAttachmentPicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = AttachmentProcessor.supportedContentTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Attach text files, PDFs, or images to your local chat."

        if panel.runModal() == .OK {
            addAttachments(from: panel.urls)
        }
    }

    public func addAttachments(from urls: [URL]) {
        statusError = nil
        Task.detached(priority: .userInitiated) {
            var loaded: [ChatAttachment] = []
            var firstError: String?

            for url in urls {
                do {
                    let attachment = try AttachmentProcessor.loadAttachment(from: url)
                    loaded.append(attachment)
                } catch {
                    if firstError == nil {
                        firstError = error.localizedDescription
                    }
                }
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.pendingAttachments.append(contentsOf: loaded)
                if let firstError {
                    self.statusError = firstError
                }
            }
        }
    }

    public func removeAttachment(id: UUID) {
        pendingAttachments.removeAll { $0.id == id }
    }

    public func removeAllImageAttachments() {
        pendingAttachments.removeAll { $0.kind == .image }
    }

    // MARK: - Chat Messaging & 120 Hz Isolated Streaming

    public func sendDraft() {
        guard canSendMessage else { return }

        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachmentsToSend = pendingAttachments
        let userMessage = ChatMessage(
            role: .user,
            content: trimmed,
            attachments: attachmentsToSend
        )

        draftText = ""
        pendingAttachments = []
        statusError = nil

        if activeConversation.messages.isEmpty && !activeConversation.isTemporary {
            activeConversation.title = generateTitle(from: trimmed, attachments: attachmentsToSend)
        }

        activeConversation.messages.append(userMessage)
        activeConversation.lastUsedModel = selectedModelName
        activeConversation.updatedAt = Date()
        persistConversationInBackground(activeConversation)

        startStreaming(for: activeConversation)
    }

    public func stopGenerating() {
        stopGenerating(for: activeConversation.id)
    }

    public func stopGenerating(for conversationID: UUID) {
        streamingTasks[conversationID]?.cancel()
        streamingTasks.removeValue(forKey: conversationID)

        if let session = activeStreams.removeValue(forKey: conversationID) {
            finalizeStream(session: session, cancelled: true)
        } else {
            inFlightConversations.removeValue(forKey: conversationID)
        }
    }

    private func stopAllGenerations() {
        let ids = Array(activeStreams.keys)
        for id in ids {
            stopGenerating(for: id)
        }
    }

    public func retryLastResponse() {
        guard !isStreaming else { return }
        guard let lastUserIdx = activeConversation.messages.lastIndex(where: { $0.role == .user }) else { return }

        if lastUserIdx + 1 < activeConversation.messages.count {
            activeConversation.messages.removeSubrange((lastUserIdx + 1)..<activeConversation.messages.count)
        }
        activeConversation.lastUsedModel = selectedModelName
        activeConversation.updatedAt = Date()
        persistConversationInBackground(activeConversation)

        startStreaming(for: activeConversation)
    }

    public func startEditingLastUserMessage() {
        guard !isStreaming,
              let lastUser = activeConversation.messages.last(where: { $0.role == .user }) else { return }
        editingMessageID = lastUser.id
        editingDraftText = lastUser.content
    }

    public func cancelEditingMessage() {
        editingMessageID = nil
        editingDraftText = ""
    }

    public func commitEditedUserMessage() {
        guard !isStreaming,
              let editingID = editingMessageID,
              let index = activeConversation.messages.firstIndex(where: { $0.id == editingID }) else { return }

        let trimmed = editingDraftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !activeConversation.messages[index].attachments.isEmpty else { return }

        activeConversation.messages[index].content = trimmed
        if index + 1 < activeConversation.messages.count {
            activeConversation.messages.removeSubrange((index + 1)..<activeConversation.messages.count)
        }

        editingMessageID = nil
        editingDraftText = ""
        activeConversation.lastUsedModel = selectedModelName
        activeConversation.updatedAt = Date()
        persistConversationInBackground(activeConversation)

        startStreaming(for: activeConversation)
    }

    private func startStreaming(for conversation: Conversation) {
        let modelToUse = selectedModelName
        guard !modelToUse.isEmpty else {
            statusError = "Select a local Ollama model first."
            return
        }

        let conversationID = conversation.id
        let lastAssistantModel = conversation.messages.last(where: { $0.role == .assistant })?.modelName
        let needsSwapIndicator = !loadedModelNames.contains(modelToUse)
            || (lastAssistantModel != nil && lastAssistantModel != modelToUse)

        let session = StreamingSession(
            conversationID: conversationID,
            modelName: modelToUse,
            isSwitchingModel: needsSwapIndicator,
            switchingModelTarget: needsSwapIndicator ? (selectedModel?.displayName ?? modelToUse) : nil
        )

        activeStreams[conversationID] = session
        inFlightConversations[conversationID] = conversation
        statusError = nil

        var historyToSend = conversation.messages
        if let systemPrompt = conversation.resolvedSystemPrompt(
            globalInstructions: settings.globalInstructions,
            globalEnabled: settings.useGlobalInstructions
        ) {
            historyToSend.insert(ChatMessage(role: .system, content: systemPrompt), at: 0)
        }
        let includeImages = selectedCapabilities.supportsVision

        streamingTasks[conversationID]?.cancel()
        streamingTasks[conversationID] = Task { [weak self] in
            guard let self else { return }

            var pendingContent = ""
            var pendingThinking = ""
            var receivedFirstToken = false
            var lastFlushTime = ContinuousClock.now
            let flushInterval: Duration = .milliseconds(16) // Smooth 60–120 Hz UI cadence

            @MainActor
            func flushBuffers() {
                guard !pendingContent.isEmpty || !pendingThinking.isEmpty else { return }
                if !pendingThinking.isEmpty {
                    session.thinking += pendingThinking
                    pendingThinking.removeAll(keepingCapacity: true)
                }
                if !pendingContent.isEmpty {
                    session.appendContent(pendingContent)
                    pendingContent.removeAll(keepingCapacity: true)
                }
                lastFlushTime = ContinuousClock.now
            }

            do {
                let stream = await self.client.streamChat(
                    model: modelToUse,
                    messages: historyToSend,
                    includeImages: includeImages
                )

                for try await delta in stream {
                    if Task.isCancelled { break }

                    if !receivedFirstToken && (!delta.content.isEmpty || !delta.thinking.isEmpty) {
                        receivedFirstToken = true
                        session.isSwitchingModel = false
                        session.switchingModelTarget = nil
                        self.loadedModelNames.insert(modelToUse)
                    }

                    if !delta.thinking.isEmpty {
                        pendingThinking += delta.thinking
                    }
                    if !delta.content.isEmpty {
                        pendingContent += delta.content
                    }

                    let elapsed = ContinuousClock.now - lastFlushTime
                    if elapsed >= flushInterval || delta.done {
                        flushBuffers()
                    }
                }

                flushBuffers()

                guard !Task.isCancelled else { return }
                self.streamingTasks.removeValue(forKey: conversationID)
                self.activeStreams.removeValue(forKey: conversationID)
                self.finalizeStream(session: session, cancelled: false)
                self.loadedModelNames = await self.client.fetchLoadedModels()
            } catch {
                flushBuffers()
                self.streamingTasks.removeValue(forKey: conversationID)
                self.activeStreams.removeValue(forKey: conversationID)
                self.finalizeStream(session: session, cancelled: true)
                if !Task.isCancelled && self.activeConversation.id == conversationID {
                    self.statusError = error.localizedDescription
                }
            }
        }
    }

    private func finalizeStream(session: StreamingSession, cancelled: Bool) {
        let conversationID = session.conversationID
        let target = inFlightConversations.removeValue(forKey: conversationID)
            ?? (activeConversation.id == conversationID ? activeConversation : nil)

        guard var conversation = target else { return }

        let hasOutput = !session.content.isEmpty
            || !session.thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        if hasOutput {
            if !session.content.isEmpty && !session.renderedSegments.isEmpty {
                MarkdownSegmentCache.shared.store(segments: session.renderedSegments, for: session.content)
            }
            let finalMessage = ChatMessage(
                id: session.messageID,
                role: .assistant,
                content: session.content,
                thinking: session.thinking.isEmpty ? nil : session.thinking,
                modelName: session.modelName
            )
            conversation.messages.append(finalMessage)
            conversation.updatedAt = Date()
        }

        if activeConversation.id == conversationID {
            activeConversation = conversation
        }

        if !conversation.isTemporary && !conversation.messages.isEmpty {
            persistConversationInBackground(conversation)
        } else if !cancelled && conversation.isTemporary && activeConversation.id == conversationID {
            activeConversation = conversation
        }
    }

    // MARK: - Helpers

    private func syncSelectedModelFromActiveConversation() {
        if let lastModel = activeConversation.lastUsedModel,
           models.contains(where: { $0.name == lastModel }) {
            selectedModelName = lastModel
        }
    }

    private func persistConversationInBackground(_ conversation: Conversation) {
        guard !conversation.isTemporary, !conversation.messages.isEmpty else { return }
        upsertSummary(from: conversation)

        let dir = settings.chatsDirectoryURL
        Task {
            do {
                try await storage.save(conversation, to: dir)
            } catch {
                statusError = "Could not save chat locally: \(error.localizedDescription)"
            }
        }
    }

    private func upsertSummary(from conversation: Conversation) {
        guard !conversation.isTemporary else { return }
        let summary = ConversationSummary(from: conversation)
        if let idx = summaries.firstIndex(where: { $0.id == summary.id }) {
            summaries[idx] = summary
        } else {
            summaries.insert(summary, at: 0)
        }
        summaries.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func scheduleDiskSearch() {
        searchTask?.cancel()
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            diskMatchedIDs = []
            return
        }

        let dir = settings.chatsDirectoryURL
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            let matched = await storage.searchConversationIDs(matching: query, in: dir)
            if !Task.isCancelled {
                diskMatchedIDs = matched
            }
        }
    }

    private func generateTitle(from text: String, attachments: [ChatAttachment]) -> String {
        let cleaned = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if !cleaned.isEmpty {
            let words = cleaned.split(separator: " ")
            let candidate = words.prefix(6).joined(separator: " ")
            if candidate.count > 44 {
                return String(candidate.prefix(44)).trimmingCharacters(in: .whitespaces) + "…"
            }
            return candidate
        }

        if let first = attachments.first {
            return "About \(first.fileName)"
        }

        return "New Chat"
    }
}
