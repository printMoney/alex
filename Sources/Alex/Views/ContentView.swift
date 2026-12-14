import SwiftUI

public struct ContentView: View {
    @Bindable var viewModel: ChatViewModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showStatusPopover = false
    @State private var showInstructionsPopover = false

    public var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(viewModel: viewModel)
                .navigationSplitViewColumnWidth(min: 230, ideal: 264, max: 330)
        } detail: {
            ChatDetailView(viewModel: viewModel)
        }
        .navigationTitle(viewModel.activeConversation.isTemporary ? "Temporary Chat" : viewModel.activeConversation.title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                ModelPickerView(viewModel: viewModel)
            }

            ToolbarItem(placement: .primaryAction) {
                LiquidGlassCluster(spacing: 6) {
                    HStack(spacing: 6) {
                        // Instructions quick popover (neutral Liquid Glass pill + crisp icon + active dot).
                        Button {
                            showInstructionsPopover.toggle()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "text.quote")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(viewModel.hasActiveInstructions ? .primary : .secondary)
                                if viewModel.hasCustomChatInstructions {
                                    Text("Custom")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                }
                                if viewModel.hasActiveInstructions {
                                    Circle()
                                        .fill(Color.accentColor)
                                        .frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .liquidGlassCapsule(interactive: true)
                        .popover(isPresented: $showInstructionsPopover, arrowEdge: .bottom) {
                            ChatInstructionsPopover(viewModel: viewModel, isPresented: $showInstructionsPopover)
                        }
                        .help("Reply Instructions (Global or This Chat)")

                        // Ollama green/red status & Local Offline pill.
                        Button {
                            showStatusPopover.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(statusDotColor)
                                    .frame(width: 7.5, height: 7.5)
                                    .shadow(color: statusDotColor.opacity(0.45), radius: 3)
                                Text("Local")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .liquidGlassCapsule(interactive: true)
                        .popover(isPresented: $showStatusPopover, arrowEdge: .bottom) {
                            ollamaStatusPopover
                        }
                        .help("\(viewModel.engineStatus.label) · 100% Offline")
                    }
                }
            }
        }
        .sheet(isPresented: $viewModel.showOllamaGuide) {
            OllamaSetupView(viewModel: viewModel)
        }
        .task {
            await viewModel.startIfNeeded()
        }
    }

    private var statusDotColor: Color {
        switch viewModel.engineStatus {
        case .running:
            return .green
        case .checking, .starting:
            return .orange
        case .notInstalled, .error:
            return .red
        }
    }

    private var ollamaStatusPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.engineStatus.label)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("http://127.0.0.1:11434 · 100% Offline")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            switch viewModel.engineStatus {
            case .running(let managed):
                Text(managed
                     ? "Alex started Ollama silently in the background and will stop it cleanly when you quit."
                     : "Connected to an already-running local Ollama service on this Mac.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            case .notInstalled:
                Text("Ollama was not found on this Mac.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button("Open Setup Guide") {
                    showStatusPopover = false
                    viewModel.showOllamaGuide = true
                }
                .glassActionButton(prominent: true)
                .controlSize(.small)
            case .error(let msg):
                Text(msg)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            case .checking, .starting:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Starting local Ollama engine…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Reconnect") {
                    Task { await viewModel.restartOllama() }
                }
                .glassActionButton(prominent: false)
                .controlSize(.small)

                Spacer()

                Button("Refresh Models") {
                    Task { await viewModel.refreshModels() }
                }
                .glassActionButton(prominent: false)
                .controlSize(.small)
                .disabled(!viewModel.engineStatus.isHealthy)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

private struct ChatInstructionsPopover: View {
    @Bindable var viewModel: ChatViewModel
    @Binding var isPresented: Bool

    private enum Mode: String, CaseIterable, Identifiable {
        case global = "Global"
        case custom = "This Chat"
        case off = "Off"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .global
    @State private var customDraft: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Reply Instructions")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                SettingsLink {
                    Text("Edit Global…")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.link)
            }

            Picker("Mode", selection: $mode) {
                ForEach(Mode.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: mode) { _, newMode in
                applyMode(newMode)
            }

            switch mode {
            case .global:
                let globalText = viewModel.settings.globalInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
                if !viewModel.settings.useGlobalInstructions {
                    Text("Global instructions are currently paused in Settings.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if globalText.isEmpty {
                    Text("No global instructions set yet. Click “Edit Global…” or open Settings (⌘,) → Instructions to tell Alex how to reply.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        Text(globalText)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                    .padding(8)
                    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }

            case .custom:
                TextEditor(text: $customDraft)
                    .font(.system(size: 12.5))
                    .frame(height: 110)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(
                        Color(nsColor: .textBackgroundColor).opacity(0.7),
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(.primary.opacity(0.12), lineWidth: 0.75)
                    )
                    .onChange(of: customDraft) { _, newValue in
                        viewModel.updateActiveChatInstructions(useGlobal: false, customText: newValue)
                    }

                Text("Applies only to this chat and stays active even if you switch models.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

            case .off:
                Text("No system prompt will be sent for this chat.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            syncFromConversation()
        }
    }

    private func syncFromConversation() {
        let convo = viewModel.activeConversation
        if let custom = convo.customInstructions, !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            mode = .custom
            customDraft = custom
        } else if convo.useGlobalInstructions {
            mode = .global
            customDraft = ""
        } else {
            mode = .off
            customDraft = ""
        }
    }

    private func applyMode(_ newMode: Mode) {
        switch newMode {
        case .global:
            viewModel.updateActiveChatInstructions(useGlobal: true, customText: nil)
        case .custom:
            if customDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                customDraft = viewModel.settings.globalInstructions
            }
            viewModel.updateActiveChatInstructions(useGlobal: false, customText: customDraft)
        case .off:
            viewModel.updateActiveChatInstructions(useGlobal: false, customText: nil)
        }
    }
}
