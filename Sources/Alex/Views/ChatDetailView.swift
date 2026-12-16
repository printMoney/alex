import SwiftUI
import UniformTypeIdentifiers

public struct ChatDetailView: View {
    @Bindable var viewModel: ChatViewModel
    @State private var isDropTargeted = false

    /// Native macOS 15+ scroll geometry state — stops auto-scrolling the millisecond
    /// the user scrolls up or opens Reasoning, preventing scroll hijacking completely.
    @State private var shouldAutoFollow = true
    @State private var isNearBottom = true
    @State private var scrollProxy: ScrollViewProxy?

    public var body: some View {
        VStack(spacing: 0) {
            topContextStrip

            ZStack(alignment: .bottom) {
                if viewModel.activeConversation.messages.isEmpty && viewModel.activeStream == nil {
                    emptyStateView
                } else {
                    messageListView
                }

                // Floating Liquid Glass "Jump to Bottom" button whenever scrolled up.
                if !isNearBottom && (!viewModel.activeConversation.messages.isEmpty || viewModel.activeStream != nil) {
                    Button {
                        shouldAutoFollow = true
                        withAnimation(.snappy(duration: 0.24)) {
                            scrollProxy?.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 11.5, weight: .semibold))
                            if viewModel.isStreaming {
                                Text("Latest")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                        }
                        .padding(.horizontal, viewModel.isStreaming ? 12 : 9)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .liquidGlassCapsule(interactive: true)
                    .padding(.bottom, 10)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .help("Jump to latest message")
                }

                if isDropTargeted {
                    dropOverlay
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if viewModel.isSwitchingModel, let target = viewModel.switchingModelTarget {
                HStack(spacing: 8) {
                    BreathingStatusLED(size: 5)
                    Text("Loading \(target) in Ollama…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .liquidGlassCapsule()
                .padding(.bottom, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let error = viewModel.statusError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.system(size: 12))
                        .lineLimit(3)
                    Spacer()
                    Button("Dismiss") {
                        viewModel.statusError = nil
                    }
                    .glassActionButton(prominent: false)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.28), lineWidth: 0.75)
                )
                .padding(.horizontal, 20)
                .padding(.bottom, 6)
            }

            ComposerBarView(viewModel: viewModel)
        }
        .background(backgroundCanvas)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
        .onChange(of: viewModel.activeConversation.id) { _, _ in
            shouldAutoFollow = true
            isNearBottom = true
        }
        .animation(.snappy(duration: 0.24), value: viewModel.isSwitchingModel)
        .animation(.snappy(duration: 0.2), value: isNearBottom)
    }

    // MARK: - Top Context Strip

    private var topContextStrip: some View {
        HStack(spacing: 10) {
            if let model = viewModel.selectedModel {
                CapabilityBadgesRow(capabilities: model.capabilities, compact: false)
            } else if viewModel.engineStatus == .notInstalled {
                Button {
                    viewModel.showOllamaGuide = true
                } label: {
                    Label("Install Ollama to get started", systemImage: "arrow.down.circle")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .glassActionButton(prominent: true)
                .controlSize(.small)
            }

            Spacer()

            if viewModel.isStreaming {
                HStack(spacing: 5) {
                    BreathingStatusLED(size: 5)
                    Text("Working")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(.primary.opacity(0.05), in: Capsule())
            }

            if viewModel.activeConversation.isTemporary {
                HStack(spacing: 5) {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 10.5))
                    Text("Temporary · Not Saved")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.purple)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.purple.opacity(0.12), in: Capsule())
                .overlay(
                    Capsule().strokeBorder(Color.purple.opacity(0.28), lineWidth: 0.5)
                )
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 48)

                VStack(spacing: 14) {
                    AlexBrandMarkView(size: 76)

                    Text("Alex")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))

                    Text(emptySubtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                }

                if viewModel.engineStatus.isHealthy && !viewModel.models.isEmpty {
                    LiquidGlassCluster(spacing: 12) {
                        HStack(spacing: 12) {
                            starterCard(
                                icon: "doc.text.magnifyingglass",
                                title: "Summarize a file",
                                prompt: "Summarize the key points of a document I'll attach and list 3 clear takeaways."
                            )
                            starterCard(
                                icon: "chevron.left.forwardslash.chevron.right",
                                title: "Write clean Swift",
                                prompt: "Write a clean Swift actor that caches values in memory with an optional expiration time."
                            )
                            starterCard(
                                icon: "lightbulb",
                                title: "Think through a plan",
                                prompt: "Help me break down a weekend side project into 3 small, concrete milestones."
                            )
                        }
                    }
                    .frame(maxWidth: 660)
                    .padding(.top, 4)
                } else if viewModel.engineStatus == .notInstalled {
                    Button {
                        viewModel.showOllamaGuide = true
                    } label: {
                        Label("Open One-Click Ollama Setup Guide", systemImage: "arrow.down.circle")
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                    }
                    .glassActionButton(prominent: true)
                    .controlSize(.large)
                }

                Spacer(minLength: 40)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
        }
    }

    private var emptySubtitle: String {
        if viewModel.activeConversation.isTemporary {
            return "Temporary mode is active. Messages stay in memory and are never written to disk."
        }
        return "Private, 100% offline AI chat running locally on Apple Silicon through Ollama."
    }

    private func starterCard(icon: String, title: String, prompt: String) -> some View {
        Button {
            shouldAutoFollow = true
            viewModel.draftText = prompt
            viewModel.sendDraft()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(prompt)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 120 Hz Non-Hijacking Message List

    private var messageListView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(viewModel.activeConversation.messages) { message in
                        MessageBubbleView(
                            message: message,
                            isLastUserMessage: message.id == viewModel.lastUserMessageID && !viewModel.isStreaming,
                            isLastAssistantMessage: message.id == viewModel.lastAssistantMessageID && !viewModel.isStreaming,
                            isEditing: viewModel.editingMessageID == message.id,
                            editingText: $viewModel.editingDraftText,
                            onStartEdit: { viewModel.startEditingLastUserMessage() },
                            onCommitEdit: {
                                shouldAutoFollow = true
                                viewModel.commitEditedUserMessage()
                            },
                            onCancelEdit: { viewModel.cancelEditingMessage() },
                            onRetry: {
                                shouldAutoFollow = true
                                viewModel.retryLastResponse()
                            },
                            onToggleReasoning: { expanded in
                                if expanded {
                                    // Immediately pause auto-follow so expanding Reasoning never drags the view down.
                                    shouldAutoFollow = false
                                }
                            }
                        )
                        .id(message.id)
                    }

                    if let stream = viewModel.activeStream {
                        StreamingBubbleView(
                            session: stream,
                            onToggleReasoning: { expanded in
                                if expanded {
                                    shouldAutoFollow = false
                                }
                            }
                        )
                        .id("active-stream-\(stream.messageID.uuidString)")
                    }

                    Color.clear
                        .frame(height: 10)
                        .id("bottom-anchor")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                let distanceFromBottom = geometry.contentSize.height - (geometry.contentOffset.y + geometry.containerSize.height)
                return distanceFromBottom < 72
            } action: { _, nearBottom in
                isNearBottom = nearBottom
                if !nearBottom {
                    shouldAutoFollow = false
                } else if nearBottom {
                    shouldAutoFollow = true
                }
            }
            .onAppear {
                scrollProxy = proxy
            }
            .background {
                if let stream = viewModel.activeStream {
                    StreamScrollObserver(session: stream) {
                        if shouldAutoFollow && isNearBottom {
                            // Direct non-animated pin keeps 120 Hz streaming smooth without stacking springs.
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                }
            }
            .onChange(of: viewModel.activeConversation.messages.count) { oldCount, newCount in
                if newCount > oldCount {
                    // Only scroll on newly appended user message or when already following.
                    if viewModel.activeConversation.messages.last?.role == .user {
                        shouldAutoFollow = true
                    }
                    if shouldAutoFollow {
                        withAnimation(.snappy(duration: 0.22)) {
                            proxy.scrollTo("bottom-anchor", anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Drop Overlay & Background

    private var dropOverlay: some View {
        VStack(spacing: 10) {
            Image(systemName: "paperclip.circle.fill")
                .font(.system(size: 36))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)
            Text("Drop text files, PDFs, or images to attach locally")
                .font(.system(size: 14, weight: .semibold))
        }
        .padding(28)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(24)
    }

    private var backgroundCanvas: some View {
        Color(nsColor: .windowBackgroundColor)
            .ignoresSafeArea()
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let directURL = item as? URL {
                        url = directURL
                    } else {
                        url = nil
                    }
                    if let url {
                        Task { @MainActor in
                            viewModel.addAttachments(from: [url])
                        }
                    }
                }
            }
        }
        return accepted
    }
}

/// Isolated O(1) scroll-follow observer: observes `session.contentRevision` so `ChatDetailView`
/// and completed messages never re-evaluate during streaming.
private struct StreamScrollObserver: View {
    let session: StreamingSession
    let onRevision: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: session.contentRevision) { _, _ in
                onRevision()
            }
    }
}
