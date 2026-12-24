import SwiftUI
import AppKit

public enum ThemeMode: String, CaseIterable, Sendable {
    case system
    case light
    case dark

    public var next: ThemeMode {
        switch self {
        case .system: return .dark
        case .dark: return .light
        case .light: return .system
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var label: String {
        switch self {
        case .system: return "Auto (macOS)"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var shortLabel: String {
        switch self {
        case .system: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    public var sfSymbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }
}

/// 100% Native macOS 27 semantic color palette — dynamically adapts to
/// macOS System Appearance (Light / Dark), User Accent Color, Wallpaper Tinting, and Increased Contrast.
public struct Palette: Sendable {
    public let bgCanvas: Color
    public let bgSidebar: Color
    public let bgToolbar: Color
    public let bgCard: Color
    public let bgHover: Color
    public let bgSelected: Color
    public let border: Color
    public let borderControl: Color
    public let imageOutline: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textMuted: Color
    public let accent: Color
    public let folder: Color
    public let code: Color
    public let image: Color
    public let markdown: Color
    public let archive: Color
    public let document: Color
    public let media: Color
    public let executable: Color
    public let success: Color
    public let warning: Color
    public let danger: Color

    public static func forMode(_ mode: ThemeMode) -> Palette {
        Palette(
            bgCanvas: Color(nsColor: .textBackgroundColor),
            bgSidebar: Color.clear,
            bgToolbar: Color(nsColor: .windowBackgroundColor).opacity(0.75),
            bgCard: Color(nsColor: .controlBackgroundColor),
            bgHover: Color(nsColor: .unemphasizedSelectedContentBackgroundColor).opacity(0.55),
            bgSelected: Color.accentColor.opacity(0.18),
            border: Color(nsColor: .separatorColor),
            borderControl: Color(nsColor: .separatorColor),
            imageOutline: Color(nsColor: .separatorColor).opacity(0.7),
            textPrimary: Color(nsColor: .labelColor),
            textSecondary: Color(nsColor: .secondaryLabelColor),
            textMuted: Color(nsColor: .secondaryLabelColor),
            accent: Color.accentColor,
            folder: Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return isDark ? .systemCyan : (.systemCyan.blended(withFraction: 0.38, of: .labelColor) ?? .systemTeal)
            }),
            code: Color(nsColor: .systemTeal),
            image: Color(nsColor: .systemPink),
            markdown: Color(nsColor: .systemIndigo),
            archive: Color(nsColor: .systemOrange),
            document: Color(nsColor: .systemBlue),
            media: Color(nsColor: .systemPurple),
            executable: Color(nsColor: .secondaryLabelColor),
            success: Color(nsColor: .systemGreen),
            warning: Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return isDark ? .systemOrange : (.systemOrange.blended(withFraction: 0.36, of: .labelColor) ?? .systemBrown)
            }),
            danger: Color(nsColor: .systemRed)
        )
    }

    public func color(for kind: FileKind) -> Color {
        switch kind {
        case .directory: return folder
        case .image: return image
        case .code: return code
        case .markdown: return markdown
        case .archive: return archive
        case .document: return document
        case .audio, .video: return media
        case .executable: return executable
        case .other: return textSecondary
        }
    }
}

/// Native macOS 27 typography (SF Pro + SF Mono) snapped to a disciplined 5-step scale (CR-102).
public enum AppFonts {
    public static func registerBundledFonts() {
        // Native macOS SF Pro & SF Mono are system-provided and optically tuned for Retina displays & SF Symbols.
    }

    /// 5-step UI scale (+1.5pt comfortable readability): 11.5 (caption), 12.5 (footnote), 14.5 (body), 16.5 (headline), 18.5 (title)
    public static let captionSize: CGFloat = 11.5
    public static let footnoteSize: CGFloat = 12.5
    public static let bodySize: CGFloat = 14.5
    public static let headlineSize: CGFloat = 16.5
    public static let titleSize: CGFloat = 18.5

    /// Live user-adjustable UI text size offset (-2.0pt to +4.0pt, persisted in UserDefaults).
    @MainActor public static var fontSizeOffset: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "ui.fontSizeOffset")
        return min(max(CGFloat(saved), -2.0), 4.0)
    }()

    @MainActor public static func ui(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let snapped: CGFloat
        switch size {
        case ..<10.75: snapped = captionSize
        case ..<12.0: snapped = footnoteSize
        case ..<14.25: snapped = bodySize
        case ..<16.25: snapped = headlineSize
        default: snapped = titleSize
        }
        return .system(size: max(9.0, snapped + fontSizeOffset), weight: weight, design: .default)
    }

    @MainActor public static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        let snapped: CGFloat
        switch size {
        case ..<10.5: snapped = captionSize
        case ..<12.0: snapped = footnoteSize
        default: snapped = bodySize
        }
        return .system(size: max(9.0, snapped + fontSizeOffset), weight: weight, design: .monospaced).monospacedDigit()
    }
}

/// 4-step concentric macOS 27 corner radius system (CR-403).
public enum AppRadius {
    public static let chip: CGFloat = 4
    public static let control: CGFloat = 6
    public static let card: CGFloat = 10
    public static let modal: CGFloat = 16
}

// MARK: - macOS 27 Liquid Glass & Vibrancy Surfaces

public struct SidebarVibrancyBackground: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .sidebar
        nsView.blendingMode = .behindWindow
    }
}

public struct AdaptiveGlassGroup<Content: View>: View {
    let spacing: CGFloat
    let content: Content

    public init(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

public extension View {
    @ViewBuilder
    func liquidGlassCapsule(interactive: Bool = true, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                self.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: .capsule
                )
            } else {
                self.glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: .capsule
                )
            }
        } else {
            self
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color(nsColor: .separatorColor), lineWidth: 0.75))
        }
    }

    @ViewBuilder
    func liquidGlassRounded(_ radius: CGFloat = 12, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
        } else {
            self
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 0.75)
                )
        }
    }
}
