import AppKit
import Foundation
import PDFKit
import UniformTypeIdentifiers

public enum AttachmentError: LocalizedError, Sendable {
    case unreadableFile(String)
    case unsupportedType(String)
    case imageEncodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableFile(let name):
            return "Could not read '\(name)'."
        case .unsupportedType(let name):
            return "Unsupported file type for '\(name)'. Attach text files, PDFs, or images."
        case .imageEncodingFailed(let name):
            return "Could not process image '\(name)'."
        }
    }
}

public struct AttachmentCompatibilityIssue: Identifiable, Sendable, Equatable {
    public let id = UUID()
    public let message: String
    public let blocksVisionPayload: Bool

    public init(message: String, blocksVisionPayload: Bool) {
        self.message = message
        self.blocksVisionPayload = blocksVisionPayload
    }
}

public enum AttachmentProcessor {
    private static let maxExtractedCharacters = 120_000
    private static let maxImageDimension: CGFloat = 1600

    public static let supportedContentTypes: [UTType] = [
        .plainText,
        .sourceCode,
        .json,
        .xml,
        .commaSeparatedText,
        .yaml,
        .pdf,
        .image
    ]

    public static func loadAttachment(from url: URL) throws -> ChatAttachment {
        let fileName = url.lastPathComponent
        let resourceValues = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        let fileSize = resourceValues?.fileSize ?? (try? Data(contentsOf: url).count) ?? 0
        let contentType = resourceValues?.contentType ?? UTType(filenameExtension: url.pathExtension)

        if let type = contentType, type.conforms(to: .image) {
            return try loadImage(from: url, fileName: fileName, fileSize: fileSize, contentType: type)
        }

        if let type = contentType, type.conforms(to: .pdf) {
            return try loadPDF(from: url, fileName: fileName, fileSize: fileSize)
        }

        if isTextLike(url: url, contentType: contentType) {
            return try loadText(from: url, fileName: fileName, fileSize: fileSize)
        }

        throw AttachmentError.unsupportedType(fileName)
    }

    public static func compatibilityIssues(
        attachments: [ChatAttachment],
        capabilities: ModelCapabilities,
        modelName: String
    ) -> [AttachmentCompatibilityIssue] {
        var issues: [AttachmentCompatibilityIssue] = []

        let imageCount = attachments.filter { $0.kind == .image }.count
        if imageCount > 0 && !capabilities.supportsVision {
            let noun = imageCount == 1 ? "an image" : "\(imageCount) images"
            issues.append(
                AttachmentCompatibilityIssue(
                    message: "\(modelName) is text-only and cannot view \(noun). Switch to a Vision model or remove the image.",
                    blocksVisionPayload: true
                )
            )
        }

        for attachment in attachments {
            if let warning = attachment.warning, !warning.isEmpty {
                issues.append(
                    AttachmentCompatibilityIssue(
                        message: "\(attachment.fileName): \(warning)",
                        blocksVisionPayload: false
                    )
                )
            }
        }

        return issues
    }

    // MARK: - Loaders

    private static func isTextLike(url: URL, contentType: UTType?) -> Bool {
        if let type = contentType {
            if type.conforms(to: .text)
                || type.conforms(to: .sourceCode)
                || type.conforms(to: .json)
                || type.conforms(to: .xml)
                || type.conforms(to: .yaml)
                || type.conforms(to: .propertyList) {
                return true
            }
        }
        let textExtensions: Set<String> = [
            "txt", "md", "markdown", "swift", "py", "js", "ts", "tsx", "jsx",
            "json", "yaml", "yml", "toml", "xml", "html", "css", "csv", "log",
            "sh", "zsh", "bash", "c", "h", "cpp", "rs", "go", "java", "kt", "rb", "sql"
        ]
        return textExtensions.contains(url.pathExtension.lowercased())
    }

    private static func loadText(from url: URL, fileName: String, fileSize: Int) throws -> ChatAttachment {
        let rawData: Data
        do {
            rawData = try Data(contentsOf: url)
        } catch {
            throw AttachmentError.unreadableFile(fileName)
        }

        let decoded = String(data: rawData, encoding: .utf8)
            ?? String(data: rawData, encoding: .isoLatin1)

        guard let text = decoded else {
            throw AttachmentError.unreadableFile(fileName)
        }

        var warning: String?
        let finalText: String
        if text.count > maxExtractedCharacters {
            finalText = String(text.prefix(maxExtractedCharacters)) + "\n\n[Truncated for local context size]"
            warning = "Large text file was truncated to fit context."
        } else {
            finalText = text
        }

        return ChatAttachment(
            fileName: fileName,
            kind: .text,
            fileSizeBytes: fileSize,
            extractedText: finalText,
            mimeType: "text/plain",
            warning: warning
        )
    }

    private static func loadPDF(from url: URL, fileName: String, fileSize: Int) throws -> ChatAttachment {
        guard let document = PDFDocument(url: url) else {
            throw AttachmentError.unreadableFile(fileName)
        }

        var pages: [String] = []
        for index in 0..<document.pageCount {
            if let pageText = document.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !pageText.isEmpty {
                pages.append("--- Page \(index + 1) ---\n\(pageText)")
            }
        }

        let combined = pages.joined(separator: "\n\n")
        var warning: String?
        let finalText: String

        if combined.isEmpty {
            finalText = ""
            warning = "No selectable text found in this PDF (it may be scanned images)."
        } else if combined.count > maxExtractedCharacters {
            finalText = String(combined.prefix(maxExtractedCharacters)) + "\n\n[Truncated for local context size]"
            warning = "Long PDF text was truncated to fit context."
        } else {
            finalText = combined
        }

        return ChatAttachment(
            fileName: fileName,
            kind: .pdf,
            fileSizeBytes: fileSize,
            extractedText: finalText,
            mimeType: "application/pdf",
            warning: warning
        )
    }

    private static func loadImage(
        from url: URL,
        fileName: String,
        fileSize: Int,
        contentType: UTType
    ) throws -> ChatAttachment {
        guard let image = NSImage(contentsOf: url),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw AttachmentError.imageEncodingFailed(fileName)
        }

        let resizedCG = resizeIfNeeded(cgImage: cgImage, maxDimension: maxImageDimension)
        let rep = NSBitmapImageRep(cgImage: resizedCG)

        let encodedData: Data?
        let mime: String
        if contentType == .png {
            encodedData = rep.representation(using: .png, properties: [:])
            mime = "image/png"
        } else {
            encodedData = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
                ?? rep.representation(using: .png, properties: [:])
            mime = "image/jpeg"
        }

        guard let finalData = encodedData else {
            throw AttachmentError.imageEncodingFailed(fileName)
        }

        return ChatAttachment(
            fileName: fileName,
            kind: .image,
            fileSizeBytes: fileSize,
            imageBase64: finalData.base64EncodedString(),
            mimeType: mime
        )
    }

    private static func resizeIfNeeded(cgImage: CGImage, maxDimension: CGFloat) -> CGImage {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let longest = max(width, height)
        guard longest > maxDimension else { return cgImage }

        let scale = maxDimension / longest
        let newWidth = max(1, Int(width * scale))
        let newHeight = max(1, Int(height * scale))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return cgImage
        }

        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return context.makeImage() ?? cgImage
    }
}

/// Thread-safe thumbnail cache so image attachments never base64-decode inside SwiftUI `body`.
public final class AttachmentThumbnailCache: @unchecked Sendable {
    public static let shared = AttachmentThumbnailCache()

    private let cache: NSCache<NSUUID, NSImage> = {
        let c = NSCache<NSUUID, NSImage>()
        c.countLimit = 100
        return c
    }()

    public func thumbnail(for attachment: ChatAttachment, maxDimension: CGFloat = 96) -> NSImage? {
        guard attachment.kind == .image, let base64 = attachment.imageBase64 else { return nil }
        let key = attachment.id as NSUUID
        if let cached = cache.object(forKey: key) {
            return cached
        }

        guard let data = Data(base64Encoded: base64),
              let fullImage = NSImage(data: data) else {
            return nil
        }

        let thumb: NSImage
        if let cgImage = fullImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let width = CGFloat(cgImage.width)
            let height = CGFloat(cgImage.height)
            let longest = max(width, height)
            if longest > maxDimension {
                let scale = maxDimension / longest
                let newW = max(1, Int(width * scale))
                let newH = max(1, Int(height * scale))
                let colorSpace = CGColorSpaceCreateDeviceRGB()
                if let ctx = CGContext(
                    data: nil,
                    width: newW,
                    height: newH,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) {
                    ctx.interpolationQuality = .medium
                    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: newW, height: newH))
                    if let scaledCG = ctx.makeImage() {
                        thumb = NSImage(cgImage: scaledCG, size: NSSize(width: newW, height: newH))
                    } else {
                        thumb = fullImage
                    }
                } else {
                    thumb = fullImage
                }
            } else {
                thumb = fullImage
            }
        } else {
            thumb = fullImage
        }

        cache.setObject(thumb, forKey: key)
        return thumb
    }
}
