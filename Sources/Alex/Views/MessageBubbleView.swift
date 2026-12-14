import AppKit
import SwiftUI

/// Isolated live-streaming assistant bubble that observes ONLY `StreamingSession`.
/// Completed messages above it remain completely untouched at 120 Hz.
public struct StreamingBubbleView: View {
    let session: StreamingSession
    let onToggleReasoning: (Bool) -> Void

    @State private var showThinking = false

    public var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    BreathingStatusLED(size: 5.5)

                    Text("Alex")
                        .font(.system(size: 12.5, weight: .semibold))

                    if !session.modelName.isEmpty {
                        Text(shortModelName(session.modelName))
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.primary.opacity(0.06), in: Capsule())
                    }
                }

                if !session.thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    DisclosureGroup(isExpanded: Binding(
                        get: { showThinking },
                        set: { expanded in
                            if expanded {
                                onToggleReasoning(true)
                            }
                            withAnimation(.snappy(duration: 0.2)) {
                                showThinking = expanded
                            }
                        }
                    )) {
                        Text(session.thinking)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "brain.head.profile")
                                .font(.system(size: 11.5, weight: .medium))
                                .symbolRenderingMode(.hierarchical)
                            Text(session.content.isEmpty ? "Reasoning…" : "Reasoning")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if session.content.isEmpty {
                    Text(session.isSwitchingModel ? "Loading model locally…" : "Thinking locally…")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                } else {
                    MarkdownContentView(text: session.content, isStreaming: true)
                        .font(.system(size: 14))
                        .lineSpacing(3.2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: 740, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.75)
            )

            Spacer(minLength: 40)
        }
    }

    private func shortModelName(_ name: String) -> String {
        name.hasSuffix(":latest") ? String(name.dropLast(":latest".count)) : name
    }
}

public struct MessageBubbleView: View {
    let message: ChatMessage
    let isLastUserMessage: Bool
    let isLastAssistantMessage: Bool
    let isEditing: Bool
    @Binding var editingText: String

    let onStartEdit: () -> Void
    let onCommitEdit: () -> Void
    let onCancelEdit: () -> Void
    let onRetry: () -> Void
    let onToggleReasoning: (Bool) -> Void

    @State private var isHovering = false
    @State private var didCopyReply = false
    @State private var showThinking = false

    public var body: some View {
        HStack(alignment: .top) {
            if message.role == .user {
                Spacer(minLength: 60)
                userBubble
            } else {
                assistantBubble
                Spacer(minLength: 40)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
    }

    // MARK: - User Message

    private var userBubble: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !message.attachments.isEmpty {
                MessageAttachmentStrip(attachments: message.attachments)
            }

            if isEditing {
                VStack(alignment: .trailing, spacing: 8) {
                    TextEditor(text: $editingText)
                        .font(.system(size: 14))
                        .frame(minWidth: 320, minHeight: 72, maxHeight: 200)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.2)
                        )

                    HStack(spacing: 8) {
                        Button("Cancel", action: onCancelEdit)
                            .glassActionButton(prominent: false)
                            .controlSize(.small)
                        Button("Save & Resend", action: onCommitEdit)
                            .glassActionButton(prominent: true)
                            .controlSize(.small)
                            .keyboardShortcut(.return, modifiers: .command)
                    }
                }
            } else if !message.content.isEmpty {
                Text(message.content)
                    .font(.system(size: 14))
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        Color.accentColor.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 0.75)
                    )
            }

            if !isEditing {
                HStack(spacing: 10) {
                    if isLastUserMessage {
                        Button(action: onStartEdit) {
                            Label("Edit", systemImage: "pencil")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Edit and resend last message")
                    }

                    Button {
                        copyToPasteboard(message.content)
                    } label: {
                        Image(systemName: didCopyReply ? "checkmark" : "document.on.document")
                            .font(.system(size: 11))
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(didCopyReply ? .green : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Copy message")
                }
                .opacity(isHovering || didCopyReply ? 1 : 0.01)
                .padding(.trailing, 4)
            }
        }
    }

    // MARK: - Assistant Message

    private var assistantBubble: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Circle()
                    .fill(AlexPalette.braunSignalRed.opacity(0.85))
                    .frame(width: 6, height: 6)

                Text("Alex")
                    .font(.system(size: 12.5, weight: .semibold))

                if let modelName = message.modelName, !modelName.isEmpty {
                    Text(shortModelName(modelName))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.primary.opacity(0.055), in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(.primary.opacity(0.07), lineWidth: 0.5)
                        )
                        .help("Generated locally by \(modelName)")
                }
            }

            if let thinking = message.thinking, !thinking.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                DisclosureGroup(isExpanded: Binding(
                    get: { showThinking },
                    set: { expanded in
                        if expanded {
                            onToggleReasoning(true)
                        }
                        withAnimation(.snappy(duration: 0.2)) {
                            showThinking = expanded
                        }
                    }
                )) {
                    Text(thinking)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                } label: {
                    Label("Reasoning", systemImage: "brain.head.profile")
                        .font(.system(size: 11.5, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if !message.content.isEmpty {
                MarkdownContentView(text: message.content, isStreaming: false)
                    .equatable()
                    .font(.system(size: 14))
                    .lineSpacing(3.2)
            }

            if !message.content.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        copyToPasteboard(message.content)
                    } label: {
                        Label(didCopyReply ? "Copied" : "Copy", systemImage: didCopyReply ? "checkmark" : "document.on.document")
                            .font(.system(size: 11.5, weight: .medium))
                            .contentTransition(.symbolEffect(.replace))
                            .foregroundStyle(didCopyReply ? .green : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Copy reply")

                    if isLastAssistantMessage {
                        Button(action: onRetry) {
                            Label("Retry", systemImage: "arrow.counterclockwise")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Regenerate reply with the currently selected model")
                    }
                }
                .padding(.top, 2)
                .opacity(isHovering || didCopyReply || isLastAssistantMessage ? 0.92 : 0.01)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: 740, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    private func shortModelName(_ name: String) -> String {
        name.hasSuffix(":latest") ? String(name.dropLast(":latest".count)) : name
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(.snappy(duration: 0.16)) {
            didCopyReply = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation(.snappy(duration: 0.16)) {
                didCopyReply = false
            }
        }
    }
}

private struct MessageAttachmentStrip: View {
    let attachments: [ChatAttachment]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(attachments) { attachment in
                HStack(spacing: 6) {
                    if attachment.kind == .image,
                       let base64 = attachment.imageBase64,
                       let data = Data(base64Encoded: base64),
                       let nsImage = NSImage(data: data) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    } else {
                        Image(systemName: attachment.kind == .pdf ? "doc.richtext" : "doc.text")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(attachment.fileName)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Text(attachment.formattedSize)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(.primary.opacity(0.10), lineWidth: 0.5)
                )
            }
        }
    }
}
