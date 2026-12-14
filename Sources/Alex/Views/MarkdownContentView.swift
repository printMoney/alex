import AppKit
import SwiftUI

/// Parsed Markdown segment cached across completed messages for locked 120 FPS scrolling.
struct MarkdownSegment: Identifiable, Sendable {
    enum ProseBlock: Sendable {
        case heading(level: Int, attributed: AttributedString)
        case divider
        case quote(AttributedString)
        case bullet(AttributedString)
        case paragraph(AttributedString)
    }

    enum Kind: Sendable {
        case prose([ProseBlock])
        case code(language: String, code: String)
    }

    let id: Int
    let kind: Kind
}

private final class CachedSegmentBox: NSObject {
    let segments: [MarkdownSegment]
    init(_ segments: [MarkdownSegment]) {
        self.segments = segments
    }
}

/// Thread-safe bounded cache preventing redundant Markdown parsing during 120 Hz scroll.
private final class MarkdownSegmentCache: @unchecked Sendable {
    static let shared = MarkdownSegmentCache()
    private let cache: NSCache<NSString, CachedSegmentBox> = {
        let c = NSCache<NSString, CachedSegmentBox>()
        c.countLimit = 250
        return c
    }()

    func segments(for text: String, allowCache: Bool) -> [MarkdownSegment] {
        if allowCache, let cached = cache.object(forKey: text as NSString) {
            return cached.segments
        }
        let parsed = Self.parse(text)
        if allowCache {
            cache.setObject(CachedSegmentBox(parsed), forKey: text as NSString)
        }
        return parsed
    }

    private static func parse(_ input: String) -> [MarkdownSegment] {
        var segments: [MarkdownSegment] = []
        let lines = input.components(separatedBy: "\n")

        var inCodeBlock = false
        var currentLang = ""
        var buffer: [String] = []
        var nextID = 0

        func flushProse() {
            let blocks = parseProseBlocks(buffer)
            if !blocks.isEmpty {
                segments.append(MarkdownSegment(id: nextID, kind: .prose(blocks)))
                nextID += 1
            }
            buffer.removeAll(keepingCapacity: true)
        }

        func flushCode() {
            let joined = buffer.joined(separator: "\n")
            segments.append(MarkdownSegment(id: nextID, kind: .code(language: currentLang, code: joined)))
            nextID += 1
            buffer.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    flushCode()
                    inCodeBlock = false
                    currentLang = ""
                } else {
                    flushProse()
                    inCodeBlock = true
                    currentLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
            } else {
                buffer.append(line)
            }
        }

        if !buffer.isEmpty {
            if inCodeBlock {
                flushCode()
            } else {
                flushProse()
            }
        }

        return segments
    }

    private static func parseProseBlocks(_ lines: [String]) -> [MarkdownSegment.ProseBlock] {
        var blocks: [MarkdownSegment.ProseBlock] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("### ") {
                blocks.append(.heading(level: 3, attributed: inlineAttributed(String(trimmed.dropFirst(4)))))
            } else if trimmed.hasPrefix("## ") {
                blocks.append(.heading(level: 2, attributed: inlineAttributed(String(trimmed.dropFirst(3)))))
            } else if trimmed.hasPrefix("# ") {
                blocks.append(.heading(level: 1, attributed: inlineAttributed(String(trimmed.dropFirst(2)))))
            } else if trimmed == "---" || trimmed == "***" {
                blocks.append(.divider)
            } else if trimmed.hasPrefix("> ") {
                blocks.append(.quote(inlineAttributed(String(trimmed.dropFirst(2)))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bullet(inlineAttributed(String(trimmed.dropFirst(2)))))
            } else {
                blocks.append(.paragraph(inlineAttributed(line)))
            }
        }
        return blocks
    }

    private static func inlineAttributed(_ raw: String) -> AttributedString {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return attributed
        }
        return AttributedString(raw)
    }
}

/// Native SwiftUI Markdown renderer with cached parsing and one-click code block copy.
public struct MarkdownContentView: View, Equatable {
    let text: String
    let isStreaming: Bool

    public init(text: String, isStreaming: Bool = false) {
        self.text = text
        self.isStreaming = isStreaming
    }

    public nonisolated static func == (lhs: MarkdownContentView, rhs: MarkdownContentView) -> Bool {
        lhs.text == rhs.text && lhs.isStreaming == rhs.isStreaming
    }

    public var body: some View {
        let segments = MarkdownSegmentCache.shared.segments(for: text, allowCache: !isStreaming)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(segments) { segment in
                switch segment.kind {
                case .code(let language, let code):
                    CodeBlockCard(language: language, code: code)
                case .prose(let blocks):
                    ProseMarkdownView(blocks: blocks)
                }
            }
        }
    }
}

private struct ProseMarkdownView: View {
    let blocks: [MarkdownSegment.ProseBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let attributed):
                    Text(attributed)
                        .font(.system(size: level == 1 ? 18 : (level == 2 ? 16 : 14.5), weight: level == 1 ? .bold : .semibold))
                        .padding(.top, level == 3 ? 4 : 6)

                case .divider:
                    Divider().padding(.vertical, 4)

                case .quote(let attributed):
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.accentColor.opacity(0.55))
                            .frame(width: 3)
                        Text(attributed)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)

                case .bullet(let attributed):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .foregroundStyle(.secondary)
                        Text(attributed)
                    }
                    .padding(.leading, 6)

                case .paragraph(let attributed):
                    Text(attributed)
                }
            }
        }
        .textSelection(.enabled)
    }
}

private struct CodeBlockCard: View {
    let language: String
    let code: String
    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language.lowercased())
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    withAnimation(.snappy(duration: 0.16)) {
                        didCopy = true
                    }
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation(.snappy(duration: 0.16)) {
                            didCopy = false
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: didCopy ? "checkmark" : "document.on.document")
                            .font(.system(size: 11, weight: .medium))
                            .contentTransition(.symbolEffect(.replace))
                        Text(didCopy ? "Copied" : "Copy")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(didCopy ? .green : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(.primary.opacity(0.05), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Copy code block")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.primary.opacity(0.035))

            Divider().opacity(0.4)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(.primary.opacity(0.09), lineWidth: 0.75)
        )
    }
}
