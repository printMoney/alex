import AppKit
import SwiftUI

/// Parsed Markdown segment cached across completed messages for locked 120 FPS scrolling.
public struct MarkdownSegment: Identifiable, Sendable, Equatable {
    public enum ProseBlock: Sendable, Equatable {
        case heading(level: Int, attributed: AttributedString)
        case divider
        case quote(AttributedString)
        case bullet(AttributedString)
        case paragraph(AttributedString)
    }

    public enum Kind: Sendable, Equatable {
        case prose([ProseBlock])
        case code(language: String, code: String)
    }

    public let id: Int
    public let kind: Kind
}

/// Incremental $O(1)$-per-frame Markdown parser for live streaming.
/// Completed lines and fenced code blocks are frozen once delimited by `\n`,
/// so earlier portions of a reply are never re-parsed as new tokens arrive.
public struct IncrementalMarkdownParser: Sendable {
    private var completedSegments: [MarkdownSegment] = []
    private var inCodeBlock = false
    private var currentLanguage = ""
    private var currentCodeLines: [String] = []
    private var currentProseBlocks: [MarkdownSegment.ProseBlock] = []
    private var pendingLineBuffer = ""
    private var nextSegmentID = 0

    public init() {}

    public mutating func append(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        pendingLineBuffer.append(chunk)

        while let newlineIndex = pendingLineBuffer.firstIndex(of: "\n") {
            let line = String(pendingLineBuffer[..<newlineIndex])
            let afterNewline = pendingLineBuffer.index(after: newlineIndex)
            pendingLineBuffer.removeSubrange(pendingLineBuffer.startIndex..<afterNewline)
            processCompleteLine(line)
        }
    }

    /// Returns frozen completed segments plus at most one live tail segment for the active line/block.
    public func snapshot() -> [MarkdownSegment] {
        var result = completedSegments
        var tailID = nextSegmentID

        if inCodeBlock {
            var codeLines = currentCodeLines
            if !pendingLineBuffer.isEmpty {
                codeLines.append(pendingLineBuffer)
            }
            if !codeLines.isEmpty || !currentLanguage.isEmpty {
                result.append(
                    MarkdownSegment(
                        id: tailID,
                        kind: .code(language: currentLanguage, code: codeLines.joined(separator: "\n"))
                    )
                )
            }
            return result
        }

        var proseBlocks = currentProseBlocks
        if !pendingLineBuffer.isEmpty {
            let trimmed = pendingLineBuffer.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                // Fence still being typed — wait until newline completes it or show raw line.
                if let block = Self.parseProseLine(pendingLineBuffer) {
                    proseBlocks.append(block)
                }
            } else if let block = Self.parseProseLine(pendingLineBuffer) {
                proseBlocks.append(block)
            }
        }

        if !proseBlocks.isEmpty {
            result.append(MarkdownSegment(id: tailID, kind: .prose(proseBlocks)))
            tailID += 1
        }

        return result
    }

    private mutating func processCompleteLine(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("```") {
            if inCodeBlock {
                flushCompletedCode()
                inCodeBlock = false
                currentLanguage = ""
            } else {
                flushCompletedProse()
                inCodeBlock = true
                currentLanguage = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            }
            return
        }

        if inCodeBlock {
            currentCodeLines.append(line)
            return
        }

        if trimmed.isEmpty {
            // Blank line closes the current prose paragraph segment cleanly.
            flushCompletedProse()
            return
        }

        if let block = Self.parseProseLine(line) {
            currentProseBlocks.append(block)
            // Freeze prose chunks every 8 lines so even dense lists without blank lines stay O(1).
            if currentProseBlocks.count >= 8 {
                flushCompletedProse()
            }
        }
    }

    private mutating func flushCompletedProse() {
        guard !currentProseBlocks.isEmpty else { return }
        completedSegments.append(MarkdownSegment(id: nextSegmentID, kind: .prose(currentProseBlocks)))
        nextSegmentID += 1
        currentProseBlocks.removeAll(keepingCapacity: true)
    }

    private mutating func flushCompletedCode() {
        let joined = currentCodeLines.joined(separator: "\n")
        completedSegments.append(MarkdownSegment(id: nextSegmentID, kind: .code(language: currentLanguage, code: joined)))
        nextSegmentID += 1
        currentCodeLines.removeAll(keepingCapacity: true)
    }

    private static func parseProseLine(_ line: String) -> MarkdownSegment.ProseBlock? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("### ") {
            return .heading(level: 3, attributed: inlineAttributed(String(trimmed.dropFirst(4))))
        } else if trimmed.hasPrefix("## ") {
            return .heading(level: 2, attributed: inlineAttributed(String(trimmed.dropFirst(3))))
        } else if trimmed.hasPrefix("# ") {
            return .heading(level: 1, attributed: inlineAttributed(String(trimmed.dropFirst(2))))
        } else if trimmed == "---" || trimmed == "***" {
            return .divider
        } else if trimmed.hasPrefix("> ") {
            return .quote(inlineAttributed(String(trimmed.dropFirst(2))))
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            return .bullet(inlineAttributed(String(trimmed.dropFirst(2))))
        } else {
            return .paragraph(inlineAttributed(line))
        }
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

private final class CachedSegmentBox: NSObject {
    let segments: [MarkdownSegment]
    init(_ segments: [MarkdownSegment]) {
        self.segments = segments
    }
}

/// Thread-safe bounded cache preventing redundant Markdown parsing during 120 Hz scroll.
public final class MarkdownSegmentCache: @unchecked Sendable {
    public static let shared = MarkdownSegmentCache()
    private let cache: NSCache<NSString, CachedSegmentBox> = {
        let c = NSCache<NSString, CachedSegmentBox>()
        c.countLimit = 250
        return c
    }()

    public func segments(for text: String, allowCache: Bool) -> [MarkdownSegment] {
        if allowCache, let cached = cache.object(forKey: text as NSString) {
            return cached.segments
        }
        var parser = IncrementalMarkdownParser()
        parser.append(text)
        let parsed = parser.snapshot()
        if allowCache {
            cache.setObject(CachedSegmentBox(parsed), forKey: text as NSString)
        }
        return parsed
    }

    /// Pre-populates the cache when a streaming reply finishes so the transition to static bubble is zero-cost.
    public func store(segments: [MarkdownSegment], for text: String) {
        guard !text.isEmpty, !segments.isEmpty else { return }
        cache.setObject(CachedSegmentBox(segments), forKey: text as NSString)
    }
}

/// Renders pre-parsed Markdown segments directly (used for both live streaming and completed messages).
public struct MarkdownSegmentsView: View {
    let segments: [MarkdownSegment]

    public init(segments: [MarkdownSegment]) {
        self.segments = segments
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(segments) { segment in
                switch segment.kind {
                case .code(let language, let code):
                    CodeBlockCard(language: language, code: code)
                        .equatable()
                case .prose(let blocks):
                    ProseMarkdownView(blocks: blocks)
                        .equatable()
                }
            }
        }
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
        MarkdownSegmentsView(segments: segments)
    }
}

private struct ProseMarkdownView: View, Equatable {
    let blocks: [MarkdownSegment.ProseBlock]

    nonisolated static func == (lhs: ProseMarkdownView, rhs: ProseMarkdownView) -> Bool {
        lhs.blocks == rhs.blocks
    }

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

private struct CodeBlockCard: View, Equatable {
    let language: String
    let code: String
    @State private var didCopy = false

    nonisolated static func == (lhs: CodeBlockCard, rhs: CodeBlockCard) -> Bool {
        lhs.language == rhs.language && lhs.code == rhs.code
    }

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
