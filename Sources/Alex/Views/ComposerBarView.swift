import AppKit
import SwiftUI

public struct ComposerBarView: View {
    @Bindable var viewModel: ChatViewModel
    @FocusState private var isComposerFocused: Bool

    public var body: some View {
        VStack(spacing: 8) {
            // Attachment compatibility warnings (e.g. image attached to text-only model).
            if !viewModel.currentAttachmentIssues.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(viewModel.currentAttachmentIssues) { issue in
                        HStack(spacing: 8) {
                            Image(systemName: issue.blocksVisionPayload ? "exclamationmark.triangle.fill" : "info.circle.fill")
                                .foregroundStyle(issue.blocksVisionPayload ? .orange : .blue)
                            Text(issue.message)
                                .font(.system(size: 12))
                                .foregroundStyle(.primary)

                            Spacer()

                            if issue.blocksVisionPayload {
                                if let visionModel = viewModel.firstVisionCapableModel {
                                    Button("Switch to \(visionModel.displayName)") {
                                        viewModel.selectModel(visionModel.name)
                                    }
                                    .glassActionButton(prominent: true)
                                    .controlSize(.mini)
                                }
                                Button("Remove Image") {
                                    viewModel.removeAllImageAttachments()
                                }
                                .glassActionButton(prominent: false)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.30), lineWidth: 0.75)
                )
            }

            // Pending attachment chips.
            if !viewModel.pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(viewModel.pendingAttachments) { attachment in
                            let incompatible = attachment.kind == .image && !viewModel.selectedCapabilities.supportsVision
                            PendingAttachmentChip(
                                attachment: attachment,
                                isIncompatible: incompatible,
                                onRemove: { viewModel.removeAttachment(id: attachment.id) }
                            )
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }

            // Main Apple 2026 Liquid Glass floating composer bar.
            HStack(alignment: .bottom, spacing: 10) {
                Button {
                    viewModel.presentAttachmentPicker()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .background(.primary.opacity(0.065), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Attach text file, PDF, or image (⌘U)")

                TextField(placeholderText, text: $viewModel.draftText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .lineLimit(1...8)
                    .focused($isComposerFocused)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .onSubmit {
                        if viewModel.canSendMessage {
                            viewModel.sendDraft()
                        }
                    }
                    .onKeyPress(.return, phases: .down) { press in
                        if press.modifiers.contains(.shift) {
                            viewModel.draftText.append("\n")
                            return .handled
                        }
                        if press.modifiers.isEmpty {
                            if viewModel.canSendMessage {
                                viewModel.sendDraft()
                            }
                            return .handled
                        }
                        return .ignored
                    }

                if viewModel.isStreaming {
                    Button {
                        viewModel.stopGenerating()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(AlexPalette.braunSignalRed, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .help("Stop generating (⌘.)")
                } else {
                    Button {
                        viewModel.sendDraft()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(viewModel.canSendMessage ? .white : .secondary)
                            .frame(width: 32, height: 32)
                            .background(
                                viewModel.canSendMessage ? Color.accentColor : Color.primary.opacity(0.08),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.canSendMessage)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .help("Send message (Return)")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.clear)
                    .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .onTapGesture {
                isComposerFocused = true
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .padding(.top, 6)
        .animation(.snappy(duration: 0.18), value: viewModel.isStreaming)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                isComposerFocused = true
            }
        }
        .onChange(of: viewModel.activeConversation.id) { _, _ in
            isComposerFocused = true
        }
    }

    private var placeholderText: String {
        if !viewModel.engineStatus.isHealthy {
            return "Waiting for local Ollama…"
        }
        if viewModel.selectedModelName.isEmpty {
            return "Install an Ollama model to start chatting…"
        }
        if viewModel.activeConversation.isTemporary {
            return "Temporary chat (not saved to disk)…"
        }
        let name = viewModel.selectedModel?.displayName ?? viewModel.selectedModelName
        return "Message \(name) locally…"
    }
}

private struct PendingAttachmentChip: View {
    let attachment: ChatAttachment
    let isIncompatible: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if attachment.kind == .image,
               let base64 = attachment.imageBase64,
               let data = Data(base64Encoded: base64),
               let nsImage = NSImage(data: data) {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(systemName: attachment.kind == .pdf ? "doc.richtext" : "doc.text")
                    .font(.system(size: 12))
                    .foregroundStyle(isIncompatible ? .orange : .secondary)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text(attachment.fileName)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Text(isIncompatible ? "Requires Vision model" : attachment.formattedSize)
                    .font(.system(size: 9.5))
                    .foregroundStyle(isIncompatible ? .orange : .secondary)
            }

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Remove attachment")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isIncompatible ? Color.orange.opacity(0.65) : Color.primary.opacity(0.10), lineWidth: 0.85)
        )
    }
}
