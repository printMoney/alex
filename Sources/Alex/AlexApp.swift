import AppKit
import SwiftUI

@MainActor
final class AlexAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct AlexApp: App {
    @NSApplicationDelegateAdaptor(AlexAppDelegate.self) private var appDelegate
    @State private var viewModel: ChatViewModel

    init() {
        let vm = ChatViewModel()
        _viewModel = State(initialValue: vm)
    }

    var body: some Scene {
        WindowGroup("Alex") {
            ContentView(viewModel: viewModel)
                .frame(minWidth: 820, minHeight: 560)
                .preferredColorScheme(viewModel.settings.appearance.colorScheme)
                .onAppear {
                    viewModel.settings.applyAppearanceToApp()
                    appDelegate.onTerminate = { [viewModel] in
                        viewModel.shutdown()
                    }
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1080, height: 740)
        .commands {
            CommandGroup(after: .toolbar) {
                Menu("Appearance") {
                    Picker("Appearance", selection: Binding(
                        get: { viewModel.settings.appearance },
                        set: { viewModel.settings.appearance = $0 }
                    )) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("New Chat") {
                    viewModel.createNewChat(temporary: false)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("New Temporary Chat") {
                    viewModel.createNewChat(temporary: true)
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("Import Chat JSON…") {
                    viewModel.importConversationFromJSON()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("Export Current Chat as Markdown…") {
                    viewModel.exportConversationAsMarkdown(viewModel.activeConversation)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(viewModel.activeConversation.messages.isEmpty)

                Divider()

                Button("Open Chats Folder in Finder") {
                    viewModel.openChatsFolderInFinder()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }

            CommandMenu("Chat") {
                Button("Attach File…") {
                    viewModel.presentAttachmentPicker()
                }
                .keyboardShortcut("u", modifiers: .command)

                Button("Retry Last Reply") {
                    viewModel.retryLastResponse()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.isStreaming || viewModel.lastUserMessageID == nil)

                Button("Edit Last Message") {
                    viewModel.startEditingLastUserMessage()
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(viewModel.isStreaming || viewModel.lastUserMessageID == nil)

                Button("Stop Generating") {
                    viewModel.stopGenerating()
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!viewModel.isStreaming)

                Divider()

                Button("Refresh Local Models") {
                    Task { await viewModel.refreshModels() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView(viewModel: viewModel)
                .preferredColorScheme(viewModel.settings.appearance.colorScheme)
        }
    }
}
