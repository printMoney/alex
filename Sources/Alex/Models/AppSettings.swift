import AppKit
import Foundation
import Observation
import SwiftUI

public enum AppAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .automatic: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .automatic: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// Opt-in permission flags architected for future capabilities.
/// All flags default to `false` (strictly contained by default).
public struct PermissionPreferences: Codable, Sendable, Equatable {
    public var allowLocalReminders: Bool = false
    public var allowUserSelectedFolders: Bool = false
    public var allowLocalCalendarRead: Bool = false
    public var allowShortcutsBridge: Bool = false

    public init(
        allowLocalReminders: Bool = false,
        allowUserSelectedFolders: Bool = false,
        allowLocalCalendarRead: Bool = false,
        allowShortcutsBridge: Bool = false
    ) {
        self.allowLocalReminders = allowLocalReminders
        self.allowUserSelectedFolders = allowUserSelectedFolders
        self.allowLocalCalendarRead = allowLocalCalendarRead
        self.allowShortcutsBridge = allowShortcutsBridge
    }

    public var isStrictlyContained: Bool {
        !allowLocalReminders && !allowUserSelectedFolders && !allowLocalCalendarRead && !allowShortcutsBridge
    }
}

public struct InstructionPreset: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let text: String

    public static let builtIn: [InstructionPreset] = [
        InstructionPreset(
            id: "easy-to-read",
            title: "Easy to Read",
            text: """
            - Put the main answer in the first sentence.
            - Use short sentences and plain, everyday words.
            - Break longer answers into short sections with clear headings and bullet points.
            - Bold only the most important words.
            - Skip filler intros and outros.
            """
        ),
        InstructionPreset(
            id: "concise",
            title: "Concise",
            text: """
            Be direct and brief. Answer in as few words as possible without leaving out key details or warnings.
            """
        ),
        InstructionPreset(
            id: "coding",
            title: "Coding Partner",
            text: """
            - Give clean, idiomatic code first, then a short explanation.
            - Point out edge cases or potential bugs clearly.
            - Prefer simple, readable solutions over clever abstractions.
            """
        )
    ]
}

@MainActor
@Observable
public final class AppSettings {
    private enum Keys {
        static let chatsDirectoryPath = "alex.chatsDirectoryPath"
        static let defaultModelName = "alex.defaultModelName"
        static let permissions = "alex.permissionPreferences"
        static let useGlobalInstructions = "alex.useGlobalInstructions"
        static let globalInstructionsFallback = "alex.globalInstructions"
        static let appearance = "alex.appearance"
    }

    private let defaults: UserDefaults
    public let instructionsFileURL: URL

    public static var defaultAlexDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Alex", isDirectory: true)
    }

    public static var defaultChatsDirectoryURL: URL {
        defaultAlexDirectoryURL.appendingPathComponent("chats", isDirectory: true)
    }

    public static var defaultInstructionsFileURL: URL {
        defaultAlexDirectoryURL.appendingPathComponent("instructions.md", isDirectory: false)
    }

    public var chatsDirectoryURL: URL {
        didSet {
            defaults.set(chatsDirectoryURL.path, forKey: Keys.chatsDirectoryPath)
        }
    }

    public var defaultModelName: String {
        didSet {
            defaults.set(defaultModelName, forKey: Keys.defaultModelName)
        }
    }

    public var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            applyAppearanceToApp()
        }
    }

    public var useGlobalInstructions: Bool {
        didSet {
            defaults.set(useGlobalInstructions, forKey: Keys.useGlobalInstructions)
        }
    }

    /// Global custom instructions sent as the system prompt at the start of every chat.
    /// Automatically saved locally to `~/Alex/instructions.md`.
    public var globalInstructions: String {
        didSet {
            persistGlobalInstructions(globalInstructions)
        }
    }

    public var permissions: PermissionPreferences {
        didSet {
            if let data = try? JSONEncoder().encode(permissions) {
                defaults.set(data, forKey: Keys.permissions)
            }
        }
    }

    public init(
        defaults: UserDefaults = .standard,
        instructionsFileURL: URL? = nil
    ) {
        self.defaults = defaults
        let resolvedInstructionsURL = instructionsFileURL ?? Self.defaultInstructionsFileURL
        self.instructionsFileURL = resolvedInstructionsURL

        if let storedPath = defaults.string(forKey: Keys.chatsDirectoryPath), !storedPath.isEmpty {
            self.chatsDirectoryURL = URL(fileURLWithPath: storedPath, isDirectory: true)
        } else {
            self.chatsDirectoryURL = Self.defaultChatsDirectoryURL
        }

        self.defaultModelName = defaults.string(forKey: Keys.defaultModelName) ?? ""

        if let rawAppearance = defaults.string(forKey: Keys.appearance),
           let parsed = AppAppearance(rawValue: rawAppearance) {
            self.appearance = parsed
        } else {
            self.appearance = .automatic
        }

        if defaults.object(forKey: Keys.useGlobalInstructions) != nil {
            self.useGlobalInstructions = defaults.bool(forKey: Keys.useGlobalInstructions)
        } else {
            self.useGlobalInstructions = true
        }

        if let fileText = try? String(contentsOf: resolvedInstructionsURL, encoding: .utf8) {
            self.globalInstructions = fileText
        } else {
            self.globalInstructions = defaults.string(forKey: Keys.globalInstructionsFallback) ?? ""
        }

        if let data = defaults.data(forKey: Keys.permissions),
           let decoded = try? JSONDecoder().decode(PermissionPreferences.self, from: data) {
            self.permissions = decoded
        } else {
            self.permissions = PermissionPreferences()
        }
    }

    public func resetChatsDirectoryToDefault() {
        chatsDirectoryURL = Self.defaultChatsDirectoryURL
    }

    public func resetAllPermissionsToContained() {
        permissions = PermissionPreferences()
    }

    public func reloadInstructionsFromDisk() {
        if let fileText = try? String(contentsOf: instructionsFileURL, encoding: .utf8),
           fileText != globalInstructions {
            globalInstructions = fileText
        }
    }

    /// Applies the selected theme (`Automatic`, `Light`, or `Dark`) to AppKit windows
    /// and syncs the running Dock icon with the active appearance.
    public func applyAppearanceToApp() {
        guard let app = NSApp else { return }
        app.appearance = appearance.nsAppearance

        switch appearance {
        case .automatic:
            // Clearing the runtime override lets macOS 26/27 render our native Liquid Glass
            // Assets.car icon stack (Light, Dark, Clear, Tinted) automatically with system theme.
            app.applicationIconImage = nil
        case .light:
            if let url = Bundle.main.url(forResource: "AlexIconLight", withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                app.applicationIconImage = Self.dockFormattedIcon(from: image)
            }
        case .dark:
            if let url = Bundle.main.url(forResource: "AlexIconDark", withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                app.applicationIconImage = Self.dockFormattedIcon(from: image)
            }
        }
    }

    /// Pads full-bleed 1024×1024 `ictool` artwork to Apple's macOS HIG Dock icon grid
    /// (832×832 centered inside a 1024×1024 transparent canvas, 96 px inset) so the
    /// runtime Dock icon matches compiled `AppIcon.icns` (`0.812` fill ratio) and other Dock apps.
    internal static func dockFormattedIcon(from source: NSImage) -> NSImage {
        let canvasPixels = 1024
        let iconSize: CGFloat = 832
        let inset = (CGFloat(canvasPixels) - iconSize) / 2.0

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: canvasPixels,
            pixelsHigh: canvasPixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return source
        }
        rep.size = NSSize(width: canvasPixels, height: canvasPixels)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            NSColor.clear.setFill()
            NSRect(x: 0, y: 0, width: canvasPixels, height: canvasPixels).fill()
            let drawRect = NSRect(x: inset, y: inset, width: iconSize, height: iconSize)
            source.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            ctx.flushGraphics()
        }
        NSGraphicsContext.restoreGraphicsState()

        let result = NSImage(size: NSSize(width: canvasPixels, height: canvasPixels))
        result.addRepresentation(rep)
        return result
    }

    private func persistGlobalInstructions(_ text: String) {
        defaults.set(text, forKey: Keys.globalInstructionsFallback)
        let dir = instructionsFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? text.write(to: instructionsFileURL, atomically: true, encoding: .utf8)
    }
}
