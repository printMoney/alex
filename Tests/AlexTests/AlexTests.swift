import AppKit
import Foundation
import Testing
@testable import Alex

@Suite("Alex Core Tests")
struct AlexTests {
    @Test("OllamaClient enforces strictly local loopback URLs")
    func enforcesLocalOnlyEndpoint() {
        #expect(OllamaClient.isLoopbackURL(URL(string: "http://127.0.0.1:11434")!))
        #expect(OllamaClient.isLoopbackURL(URL(string: "http://localhost:11434")!))
        #expect(!OllamaClient.isLoopbackURL(URL(string: "https://api.openai.com")!))
        #expect(!OllamaClient.isLoopbackURL(URL(string: "http://192.168.1.50:11434")!))

        #expect(throws: OllamaClientError.self) {
            _ = try OllamaClient(baseURL: URL(string: "https://example.com")!)
        }
    }

    @Test("Capability detection reads Ollama /api/show capabilities and fallback fields")
    func detectsModelCapabilities() throws {
        let json = """
        {
          "capabilities": ["completion", "vision", "tools", "thinking"],
          "details": {
            "family": "gemma4",
            "parameter_size": "12B",
            "quantization_level": "Q4_K_M"
          },
          "model_info": {
            "gemma4.context_length": 131072
          }
        }
        """
        let decoded = try JSONDecoder().decode(OllamaShowResponse.self, from: Data(json.utf8))
        let caps = decoded.detectCapabilities()

        #expect(caps.supportsText)
        #expect(caps.supportsVision)
        #expect(caps.supportsTools)
        #expect(caps.supportsThinking)
        #expect(caps.parameterSize == "12B")
        #expect(caps.quantization == "Q4_K_M")
        #expect(caps.contextLength == 131072)
    }

    @Test("Attachment compatibility warns when an image is attached to a text-only model")
    func warnsOnImageWithTextOnlyModel() {
        let image = ChatAttachment(
            fileName: "diagram.png",
            kind: .image,
            fileSizeBytes: 2048,
            imageBase64: "AAAA",
            mimeType: "image/png"
        )
        let textOnly = ModelCapabilities(supportsText: true, supportsVision: false)
        let visionCapable = ModelCapabilities(supportsText: true, supportsVision: true)

        let issuesForTextOnly = AttachmentProcessor.compatibilityIssues(
            attachments: [image],
            capabilities: textOnly,
            modelName: "llama3.2"
        )
        #expect(issuesForTextOnly.count == 1)
        #expect(issuesForTextOnly[0].blocksVisionPayload)

        let issuesForVision = AttachmentProcessor.compatibilityIssues(
            attachments: [image],
            capabilities: visionCapable,
            modelName: "gemma4"
        )
        #expect(issuesForVision.isEmpty)
    }

    @Test("ChatStorage lazy-loads summaries, wakes chats on demand, skips temporary chats, and exports Markdown")
    func chatStorageRoundTrip() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("alex-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = ChatStorage()
        let savedChat = Conversation(
            title: "Local Privacy Plan",
            messages: [
                ChatMessage(role: .user, content: "Hello Alex"),
                ChatMessage(role: .assistant, content: "Hi! Running locally.", modelName: "gemma4:latest")
            ],
            isPinned: true,
            lastUsedModel: "gemma4:latest",
            isTemporary: false
        )
        try await storage.save(savedChat, to: tempDir)

        let temporaryChat = Conversation(
            title: "Temporary Chat",
            messages: [ChatMessage(role: .user, content: "Ephemeral")],
            isTemporary: true
        )
        try await storage.save(temporaryChat, to: tempDir)

        // Lightweight summary load keeps message payloads asleep.
        let summaries = try await storage.loadSummaries(from: tempDir)
        #expect(summaries.count == 1)
        #expect(summaries[0].id == savedChat.id)
        #expect(summaries[0].isPinned)

        // Wake single chat on demand.
        let woken = try await storage.loadConversation(id: savedChat.id, from: tempDir)
        #expect(woken?.messages.last?.modelName == "gemma4:latest")

        // Background disk search finds message content in sleeping chats.
        let searchHits = await storage.searchConversationIDs(matching: "running locally", in: tempDir)
        #expect(searchHits.contains(savedChat.id))

        let markdown = savedChat.exportAsMarkdown()
        #expect(markdown.contains("# Local Privacy Plan"))
        #expect(markdown.contains("gemma4:latest"))
    }

    @Test("Default permissions are strictly contained (all OFF)")
    func defaultPermissionsAreOff() {
        let defaults = PermissionPreferences()
        #expect(defaults.isStrictlyContained)
        #expect(!defaults.allowLocalReminders)
        #expect(!defaults.allowUserSelectedFolders)
        #expect(!defaults.allowLocalCalendarRead)
        #expect(!defaults.allowShortcutsBridge)
    }

    @Test("Conversation resolves global, per-chat custom, and disabled instructions cleanly")
    func resolvesSystemPromptInstructions() {
        var convo = Conversation(title: "Test")
        #expect(convo.resolvedSystemPrompt(globalInstructions: "Be brief.", globalEnabled: true) == "Be brief.")
        #expect(convo.resolvedSystemPrompt(globalInstructions: "Be brief.", globalEnabled: false) == nil)

        convo.useGlobalInstructions = false
        #expect(convo.resolvedSystemPrompt(globalInstructions: "Be brief.", globalEnabled: true) == nil)

        convo.customInstructions = "Reply only in bullet points."
        #expect(convo.resolvedSystemPrompt(globalInstructions: "Be brief.", globalEnabled: true) == "Reply only in bullet points.")
    }

    @Test("AppSettings persists global instructions locally to instructions.md")
    @MainActor
    func persistsInstructionsToMarkdownFile() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("alex-instructions-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("instructions.md")
        let suiteName = "alex.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults, instructionsFileURL: fileURL)
        settings.globalInstructions = "Use short sentences and plain words."

        let diskText = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(diskText == "Use short sentences and plain words.")

        let reloaded = AppSettings(defaults: defaults, instructionsFileURL: fileURL)
        #expect(reloaded.globalInstructions == "Use short sentences and plain words.")
    }

    @Test("AppSettings defaults appearance to Automatic and persists Light/Dark overrides")
    @MainActor
    func appearanceDefaultsToAutomatic() {
        let suiteName = "alex.appearance.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.appearance == .automatic)
        #expect(settings.appearance.colorScheme == nil)
        #expect(settings.appearance.nsAppearance == nil)

        settings.appearance = .dark
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.appearance == .dark)
        #expect(reloaded.appearance.colorScheme == .dark)
    }

    @Test("AppSettings.dockFormattedIcon pads full-bleed 1024px artwork to Apple HIG 0.8125 fill ratio")
    @MainActor
    func dockFormattedIconMatchesHIGPadding() throws {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 1024,
            pixelsHigh: 1024,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        rep.size = NSSize(width: 1024, height: 1024)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.black.setFill()
        NSRect(x: 0, y: 0, width: 1024, height: 1024).fill()
        NSGraphicsContext.restoreGraphicsState()

        let source = NSImage(size: NSSize(width: 1024, height: 1024))
        source.addRepresentation(rep)

        let padded = AppSettings.dockFormattedIcon(from: source)
        let tiff = try #require(padded.tiffRepresentation)
        let outRep = try #require(NSBitmapImageRep(data: tiff))

        var minX = outRep.pixelsWide
        var maxX = 0
        for x in 0..<outRep.pixelsWide {
            if let c = outRep.colorAt(x: x, y: outRep.pixelsHigh / 2), c.alphaComponent > 0.5 {
                minX = min(minX, x)
                maxX = max(maxX, x)
            }
        }
        let fillRatio = Double(maxX - minX + 1) / Double(outRep.pixelsWide)
        #expect(outRep.pixelsWide == 1024)
        #expect(outRep.pixelsHigh == 1024)
        #expect(fillRatio > 0.80 && fillRatio < 0.83)
    }
}
