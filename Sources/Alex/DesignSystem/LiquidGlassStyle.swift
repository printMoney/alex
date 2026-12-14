import AppKit
import SwiftUI

/// Dieter Rams / Braun signature accent palette.
public enum AlexPalette {
    public static let braunSignalRed = Color(red: 0.90, green: 0.17, blue: 0.12)
    public static let braunSignalRedBright = Color(red: 0.98, green: 0.27, blue: 0.20)
}

/// Tactful Dieter Rams breathing indicator LED shown ONLY while a chat is actively thinking/streaming.
public struct BreathingStatusLED: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isGlowing = false
    let size: CGFloat

    public init(size: CGFloat = 6.5) {
        self.size = size
    }

    public var body: some View {
        let color = colorScheme == .dark ? AlexPalette.braunSignalRedBright : AlexPalette.braunSignalRed
        ZStack {
            Circle()
                .fill(color.opacity(isGlowing ? 0.36 : 0.08))
                .frame(width: size * 2.3, height: size * 2.3)
                .scaleEffect(isGlowing ? 1.15 : 0.78)

            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .opacity(isGlowing ? 1.0 : 0.62)
        }
        .frame(width: size * 2.4, height: size * 2.4)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.35).repeatForever(autoreverses: true)) {
                isGlowing = true
            }
        }
    }
}

/// Renders Alex's Dieter Rams concentric-ring app mark, adapting automatically to Light & Dark themes.
public struct AlexBrandMarkView: View {
    @Environment(\.colorScheme) private var colorScheme
    let size: CGFloat

    public init(size: CGFloat = 68) {
        self.size = size
    }

    public var body: some View {
        let resourceName = colorScheme == .dark ? "AlexIconDark" : "AlexIconLight"
        if let url = Bundle.main.url(forResource: resourceName, withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.14), radius: size * 0.12, x: 0, y: size * 0.05)
        } else {
            vectorFallback
        }
    }

    private var vectorFallback: some View {
        let isDark = colorScheme == .dark
        let ringColor: Color = isDark ? Color(white: 0.90) : Color(white: 0.10)
        let dotColor: Color = isDark ? AlexPalette.braunSignalRedBright : AlexPalette.braunSignalRed

        return ZStack {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isDark
                            ? [Color(white: 0.15), Color(white: 0.07)]
                            : [Color(white: 0.99), Color(white: 0.94)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                        .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 1)
                )

            Circle()
                .strokeBorder(ringColor, lineWidth: size * 0.040)
                .frame(width: size * 0.66, height: size * 0.66)

            Circle()
                .strokeBorder(ringColor, lineWidth: size * 0.028)
                .frame(width: size * 0.55, height: size * 0.55)

            Circle()
                .fill(dotColor)
                .frame(width: size * 0.06, height: size * 0.06)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(isDark ? 0.45 : 0.12), radius: size * 0.12, x: 0, y: size * 0.05)
    }
}

/// Groups adjacent Liquid Glass controls using macOS 26+ `GlassEffectContainer`.
public struct LiquidGlassCluster<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    public init(spacing: CGFloat = 8, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Liquid Glass design primitives using native macOS 26+ `glassEffect`
/// with graceful translucent material fallbacks on macOS 15.
public struct LiquidGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tintColor: Color?

    public func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if let tintColor {
                content
                    .glassEffect(
                        interactive ? .regular.tint(tintColor).interactive() : .regular.tint(tintColor),
                        in: shape
                    )
            } else {
                content
                    .glassEffect(
                        interactive ? .regular.interactive() : .regular,
                        in: shape
                    )
            }
        } else {
            content
                .background {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tintColor {
                                shape.fill(tintColor.opacity(0.10))
                            }
                        }
                        .overlay {
                            shape.strokeBorder(.primary.opacity(0.10), lineWidth: 0.75)
                        }
                }
                .shadow(color: .black.opacity(0.06), radius: 10, x: 0, y: 4)
        }
    }
}

public extension View {
    func liquidGlass<S: InsettableShape>(
        in shape: S = RoundedRectangle(cornerRadius: 18, style: .continuous),
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(LiquidGlassSurfaceModifier(shape: shape, interactive: interactive, tintColor: tint))
    }

    func liquidGlassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(LiquidGlassSurfaceModifier(shape: Capsule(), interactive: interactive, tintColor: tint))
    }

    @ViewBuilder
    func glassActionButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}

public struct CapabilityBadge: View {
    let icon: String
    let label: String
    let tint: Color

    public init(icon: String, label: String, tint: Color = .secondary) {
        self.icon = icon
        self.label = label
        self.tint = tint
    }

    public var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
            Text(label)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(tint.opacity(0.10), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(tint.opacity(0.16), lineWidth: 0.5)
        )
    }
}

public struct CapabilityBadgesRow: View {
    let capabilities: ModelCapabilities
    let compact: Bool

    public init(capabilities: ModelCapabilities, compact: Bool = false) {
        self.capabilities = capabilities
        self.compact = compact
    }

    public var body: some View {
        HStack(spacing: 5) {
            CapabilityBadge(icon: "text.alignleft", label: "Text", tint: .blue)

            if capabilities.supportsVision {
                CapabilityBadge(icon: "eye", label: "Vision", tint: .purple)
            }

            if capabilities.supportsTools {
                CapabilityBadge(icon: "wrench.and.screwdriver", label: "Tools", tint: .orange)
            }

            if capabilities.supportsThinking {
                CapabilityBadge(icon: "brain.head.profile", label: "Reasoning", tint: .indigo)
            }

            if let size = capabilities.parameterSize, !size.isEmpty {
                CapabilityBadge(icon: "cpu", label: size, tint: .secondary)
            }

            if !compact, let quant = capabilities.quantization, !quant.isEmpty {
                CapabilityBadge(icon: "square.stack.3d.up", label: quant, tint: .secondary)
            }
        }
    }
}
