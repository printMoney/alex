import AppKit
import SwiftUI

public struct OllamaSetupView: View {
    @Bindable var viewModel: ChatViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var copiedBrew = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                AlexBrandMarkView(size: 52)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Ollama Not Found on This Mac")
                        .font(.system(size: 17, weight: .semibold))
                    Text("Alex runs 100% locally using Ollama — zero cloud accounts needed.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                setupStep(
                    number: "1",
                    title: "Install Ollama for Mac",
                    subtitle: "Download the official Apple Silicon installer or install via Homebrew."
                ) {
                    HStack(spacing: 10) {
                        Button {
                            if let url = URL(string: "https://ollama.com/download/mac") {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            Label("Download Ollama", systemImage: "arrow.down.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)

                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("brew install ollama", forType: .string)
                            copiedBrew = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copiedBrew = false
                            }
                        } label: {
                            Label(copiedBrew ? "Copied!" : "Copy `brew install ollama`", systemImage: copiedBrew ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                    }
                }

                setupStep(
                    number: "2",
                    title: "Download one local model",
                    subtitle: "Run `ollama pull gemma4` (or any model you like) once so Alex can chat offline."
                ) {
                    EmptyView()
                }

                setupStep(
                    number: "3",
                    title: "Let Alex handle the rest",
                    subtitle: "Alex starts Ollama silently in the background with zero terminal windows."
                ) {
                    EmptyView()
                }
            }

            Divider()

            HStack {
                Button("Close") {
                    viewModel.showOllamaGuide = false
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    Task {
                        await viewModel.connectToOllama()
                        if viewModel.engineStatus.isHealthy {
                            dismiss()
                        }
                    }
                } label: {
                    Label("Check Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private func setupStep<ActionContent: View>(
        number: String,
        title: String,
        subtitle: String,
        @ViewBuilder action: () -> ActionContent
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.accentColor, in: Circle())

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                action()
            }
        }
    }
}
