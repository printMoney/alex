import AppKit
import SwiftUI

public struct SettingsView: View {
    @Bindable var viewModel: ChatViewModel
    @Environment(\.colorScheme) private var colorScheme

    public var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            instructionsTab
                .tabItem {
                    Label("Instructions", systemImage: "text.quote")
                }

            securityTab
                .tabItem {
                    Label("Security & Permissions", systemImage: "lock.shield")
                }
        }
        .frame(width: 560, height: 470)
    }

    // MARK: - General Tab

    private var generalTab: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: Binding(
                    get: { viewModel.settings.appearance },
                    set: { viewModel.settings.appearance = $0 }
                )) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)

                Text(appearanceDescription)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Section("Local Chat Storage") {
                LabeledContent("Chats Folder") {
                    Text(viewModel.settings.chatsDirectoryURL.path)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                HStack(spacing: 10) {
                    Button {
                        viewModel.openChatsFolderInFinder()
                    } label: {
                        Label("Open Folder in Finder", systemImage: "folder")
                    }

                    Button("Change Folder…") {
                        chooseChatsFolder()
                    }

                    Spacer()

                    Button("Reset Default") {
                        viewModel.settings.resetChatsDirectoryToDefault()
                        viewModel.loadSavedConversations()
                    }
                    .disabled(viewModel.settings.chatsDirectoryURL == AppSettings.defaultChatsDirectoryURL)
                }

                Text("Every saved conversation is stored as a human-readable JSON file you own. Temporary chats are never written to disk.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Section("Default Model") {
                if viewModel.models.isEmpty {
                    Text("No local Ollama models detected yet.")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Default Model", selection: Binding(
                        get: { viewModel.settings.defaultModelName },
                        set: { viewModel.settings.defaultModelName = $0 }
                    )) {
                        Text("Auto (First Available)").tag("")
                        ForEach(viewModel.models) { model in
                            Text(model.displayName).tag(model.name)
                        }
                    }
                }
            }

            Section("Local Ollama Engine") {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(viewModel.engineStatus.isHealthy ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text(viewModel.engineStatus.label)
                            .font(.system(size: 12.5, weight: .medium))
                    }
                }

                LabeledContent("Endpoint") {
                    Text("http://127.0.0.1:11434 (Loopback Only)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("Reconnect / Restart Ollama") {
                        Task { await viewModel.restartOllama() }
                    }
                    Button("Refresh Models") {
                        Task { await viewModel.refreshModels() }
                    }
                    .disabled(!viewModel.engineStatus.isHealthy)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Instructions Tab

    private var instructionsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Instructions")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Tell Alex how you prefer answers to be written. Sent as the system prompt for every chat.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle("Active", isOn: Binding(
                    get: { viewModel.settings.useGlobalInstructions },
                    set: { viewModel.settings.useGlobalInstructions = $0 }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Enable or pause global instructions")
            }

            // Starter preset chips.
            HStack(spacing: 6) {
                Text("Presets:")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)

                ForEach(InstructionPreset.builtIn) { preset in
                    Button(preset.title) {
                        viewModel.settings.globalInstructions = preset.text
                        viewModel.settings.useGlobalInstructions = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                if !viewModel.settings.globalInstructions.isEmpty {
                    Button("Clear") {
                        viewModel.settings.globalInstructions = ""
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(.secondary)
                }
            }

            // Claude-style plain text box for personal reply preferences.
            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(
                    get: { viewModel.settings.globalInstructions },
                    set: { viewModel.settings.globalInstructions = $0 }
                ))
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(10)
                .opacity(viewModel.settings.useGlobalInstructions ? 1.0 : 0.55)

                if viewModel.settings.globalInstructions.isEmpty {
                    Text("Example: Put the main answer in the first line. Use short sentences, plain everyday words, and bullet points instead of walls of text.")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Color(nsColor: .textBackgroundColor).opacity(0.65),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(0.12), lineWidth: 0.75)
            )

            HStack {
                Text("Saved locally to ~/Alex/instructions.md · Local models follow short bullet points best.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    viewModel.revealInstructionsFileInFinder()
                } label: {
                    Label("Show in Finder", systemImage: "folder")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(20)
        .onAppear {
            viewModel.settings.reloadInstructionsFromDisk()
        }
    }

    // MARK: - Security & Permissions Tab

    private var securityTab: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(.green)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Contained by Default · 100% Local & Offline")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("Alex makes zero cloud calls, collects zero telemetry, and requires zero accounts. By default, the AI only sees what you type or attach in the chat window — it cannot access your files, terminal, or Mac apps.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                Toggle(isOn: Binding(
                    get: { viewModel.settings.permissions.allowLocalReminders },
                    set: { viewModel.settings.permissions.allowLocalReminders = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Local Mac Reminders")
                            v2PreviewPill
                        }
                        Text("Allow the AI to read or create Apple Reminders locally on your Mac.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { viewModel.settings.permissions.allowUserSelectedFolders },
                    set: { viewModel.settings.permissions.allowUserSelectedFolders = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("User-Selected Folder Access")
                            v2PreviewPill
                        }
                        Text("Allow read-only search inside folders you explicitly grant via macOS Open Panel.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { viewModel.settings.permissions.allowLocalCalendarRead },
                    set: { viewModel.settings.permissions.allowLocalCalendarRead = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Local Calendar Read Access")
                            v2PreviewPill
                        }
                        Text("Allow the AI to check your upcoming local calendar events.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { viewModel.settings.permissions.allowShortcutsBridge },
                    set: { viewModel.settings.permissions.allowShortcutsBridge = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Apple Shortcuts Bridge")
                            v2PreviewPill
                        }
                        Text("Allow running explicitly approved macOS Shortcuts with confirmation.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Opt-In System Capabilities (All OFF by Default)")
            } footer: {
                HStack {
                    Text("v1 stays strictly contained: these opt-in switches prepare your policy for upcoming v2 integrations and execute no external actions in v1.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Spacer()

                    if !viewModel.settings.permissions.isStrictlyContained {
                        Button("Reset All OFF") {
                            viewModel.settings.resetAllPermissionsToContained()
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("Local-Only Data Ownership") {
                Text("All saved chats live in \(viewModel.settings.chatsDirectoryURL.path) as plain JSON files. Nothing ever leaves 127.0.0.1.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var v2PreviewPill: some View {
        Text("v2 Opt-In")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(.primary.opacity(0.07), in: Capsule())
    }

    private var appearanceDescription: String {
        switch viewModel.settings.appearance {
        case .automatic:
            let active = colorScheme == .dark ? "Dark" : "Light"
            return "Automatic follows your Mac's system theme (currently \(active)). Both the app UI and icon adapt automatically."
        case .light:
            return "Always uses Light theme with the light ceramic app icon."
        case .dark:
            return "Always uses Dark theme with the dark obsidian app icon."
        }
    }

    private func chooseChatsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Chats Folder"

        if panel.runModal() == .OK, let url = panel.url {
            viewModel.changeChatsDirectory(to: url)
        }
    }
}
