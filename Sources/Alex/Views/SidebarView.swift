import SwiftUI

public struct SidebarView: View {
    @Bindable var viewModel: ChatViewModel

    @State private var renamingSummary: ConversationSummary?
    @State private var renameDraft: String = ""
    @State private var hoveredID: UUID?

    public var body: some View {
        VStack(spacing: 0) {
            // Modern Apple 2026 Liquid Glass sidebar actions.
            VStack(spacing: 10) {
                LiquidGlassCluster(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            viewModel.createNewChat(temporary: false)
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "plus")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("New Chat")
                                    .font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Text("⌘N")
                                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .liquidGlassCapsule(interactive: true)
                        .help("Start a new local chat (⌘N)")

                        Button {
                            viewModel.toggleTemporaryChat()
                        } label: {
                            Image(systemName: viewModel.activeConversation.isTemporary ? "eye.slash.fill" : "eye.slash")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(viewModel.activeConversation.isTemporary ? .white : .secondary)
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .liquidGlass(
                            in: Circle(),
                            interactive: true,
                            tint: viewModel.activeConversation.isTemporary ? .purple : nil
                        )
                        .help("New Temporary Chat — not saved to disk (⇧⌘N)")
                    }
                }

                // Clean capsule search field.
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Search chats", text: $viewModel.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                    if !viewModel.searchQuery.isEmpty {
                        Button {
                            viewModel.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.primary.opacity(0.055), in: Capsule())
                .overlay(
                    Capsule().strokeBorder(.primary.opacity(0.06), lineWidth: 0.5)
                )
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)

            // Calm, 120 Hz scrollable conversation list — ZERO ticking timers.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !viewModel.pinnedSummaries.isEmpty {
                        sectionHeader("Pinned")
                        ForEach(viewModel.pinnedSummaries) { summary in
                            conversationRow(summary)
                        }
                    }

                    sectionHeader(viewModel.pinnedSummaries.isEmpty ? "Chats" : "Recent")

                    if viewModel.unpinnedSummaries.isEmpty && viewModel.pinnedSummaries.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(viewModel.searchQuery.isEmpty ? "No saved chats yet" : "No matching chats")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            if viewModel.searchQuery.isEmpty {
                                Text("Chats save automatically to ~/Alex/chats/.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                    } else {
                        ForEach(viewModel.unpinnedSummaries) { summary in
                            conversationRow(summary)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }

            Divider().opacity(0.4)

            // Minimal privacy & local storage footer.
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 11))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.green)
                    Text("Local & Offline")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    viewModel.importConversationFromJSON()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Import chat JSON (⇧⌘I)")

                Button {
                    viewModel.openChatsFolderInFinder()
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Open ~/Alex/chats/ in Finder (⇧⌘O)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .sheet(item: $renamingSummary) { summary in
            VStack(alignment: .leading, spacing: 14) {
                Text("Rename Chat")
                    .font(.headline)

                TextField("Chat title", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        viewModel.renameConversation(id: summary.id, newTitle: renameDraft)
                        renamingSummary = nil
                    }

                HStack {
                    Spacer()
                    Button("Cancel") {
                        renamingSummary = nil
                    }
                    .keyboardShortcut(.cancelAction)

                    Button("Save") {
                        viewModel.renameConversation(id: summary.id, newTitle: renameDraft)
                        renamingSummary = nil
                    }
                    .glassActionButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 340)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 4)
    }

    private func conversationRow(_ summary: ConversationSummary) -> some View {
        let isSelected = viewModel.activeConversation.id == summary.id && !viewModel.activeConversation.isTemporary
        let isWorking = viewModel.isConversationWorking(summary.id)
        let isHovered = hoveredID == summary.id

        return Button {
            viewModel.selectConversation(id: summary.id)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 5) {
                        if summary.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.orange)
                        }
                        Text(summary.title)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    if let model = summary.lastUsedModel, !model.isEmpty {
                        Text(model.hasSuffix(":latest") ? String(model.dropLast(":latest".count)) : model)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                // Tactful Dieter Rams breathing indicator light ONLY while actively working.
                if isWorking {
                    BreathingStatusLED(size: 5.5)
                        .help("Thinking locally…")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(.primary.opacity(0.09))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                        )
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(.primary.opacity(0.045))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredID = hovering ? summary.id : (hoveredID == summary.id ? nil : hoveredID)
        }
        .contextMenu {
            Button {
                renameDraft = summary.title
                renamingSummary = summary
            } label: {
                Label("Rename…", systemImage: "pencil")
            }

            Button {
                viewModel.togglePin(id: summary.id)
            } label: {
                Label(summary.isPinned ? "Unpin" : "Pin to Top", systemImage: summary.isPinned ? "pin.slash" : "pin")
            }

            Button {
                viewModel.exportConversationAsMarkdown(id: summary.id)
            } label: {
                Label("Export as Markdown…", systemImage: "square.and.arrow.up")
            }

            Divider()

            Button(role: .destructive) {
                viewModel.deleteConversation(id: summary.id)
            } label: {
                Label("Delete Chat", systemImage: "trash")
            }
        }
    }
}
