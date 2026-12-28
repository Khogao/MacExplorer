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

public enum IconStyle: String, CaseIterable, Codable, Sendable {
    case nativeFinder = "finder"
    case windowsExplorer = "windows"

    public var label: String {
        switch self {
        case .nativeFinder: return "macOS / Finder (Default)"
        case .windowsExplorer: return "Windows Explorer"
        }
    }

    public var subtitle: String {
        switch self {
        case .nativeFinder: return "Native SF Symbols with Finder-blue folders"
        case .windowsExplorer: return "Classic Windows 11 golden folders & color-coded document sheets"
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
    public let iconStyle: IconStyle

    public static func forMode(_ mode: ThemeMode, iconStyle: IconStyle = .nativeFinder) -> Palette {
        Palette(
            bgCanvas: Color(nsColor: .textBackgroundColor),
            bgSidebar: Color.clear,
            bgToolbar: Color(nsColor: .windowBackgroundColor).opacity(0.75),
            bgCard: Color(nsColor: .controlBackgroundColor),
            bgHover: Color(nsColor: .unemphasizedSelectedContentBackgroundColor).opacity(0.55),
            bgSelected: Color.accentColor.opacity(0.18),
            border: Color(nsColor: .separatorColor),
            borderControl: Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return NSColor.tertiaryLabelColor.withAlphaComponent(isDark ? 0.50 : 0.62)
            }),
            imageOutline: Color(nsColor: .separatorColor).opacity(0.7),
            textPrimary: Color(nsColor: .labelColor),
            textSecondary: Color(nsColor: .secondaryLabelColor),
            textMuted: Color(nsColor: .secondaryLabelColor),
            accent: Color.accentColor,
            folder: Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return isDark ? .systemCyan : (.systemCyan.blended(withFraction: 0.18, of: .systemBlue) ?? .systemCyan)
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
            danger: Color(nsColor: .systemRed),
            iconStyle: iconStyle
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

/// Pure-SwiftUI Windows 11 File Explorer-style folder & document icon renderer.
/// Uses `Canvas` vector paths so icons stay Retina-crisp at any size (12pt–64pt) with zero external assets.
public struct WindowsExplorerIconView: View {
    public let isDir: Bool
    public let kind: FileKind
    public let size: CGFloat

    public init(isDir: Bool, kind: FileKind, size: CGFloat) {
        self.isDir = isDir
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        Canvas { ctx, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            if isDir || kind == .directory {
                drawWindowsFolder(ctx: &ctx, w: w, h: h, withZipper: false)
            } else if kind == .archive {
                drawWindowsFolder(ctx: &ctx, w: w, h: h, withZipper: true)
            } else {
                drawWindowsFile(ctx: &ctx, w: w, h: h, kind: kind)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func drawWindowsFolder(ctx: inout GraphicsContext, w: CGFloat, h: CGFloat, withZipper: Bool) {
        let backGold = Color(red: 224/255, green: 168/255, blue: 42/255)
        let frontGold = Color(red: 252/255, green: 211/255, blue: 77/255)
        let rimGold = Color(red: 196/255, green: 138/255, blue: 22/255)
        let highlight = Color(red: 255/255, green: 235/255, blue: 150/255)

        // Back plate + folder tab
        let tabRect = CGRect(x: w * 0.06, y: h * 0.14, width: w * 0.42, height: h * 0.24)
        ctx.fill(Path(roundedRect: tabRect, cornerRadius: max(1.5, h * 0.09)), with: .color(backGold))

        let backRect = CGRect(x: w * 0.06, y: h * 0.24, width: w * 0.88, height: h * 0.62)
        ctx.fill(Path(roundedRect: backRect, cornerRadius: max(1.5, h * 0.1)), with: .color(backGold))

        // White paper sheet peeking out (signature Windows 11 Explorer touch)
        let paperRect = CGRect(x: w * 0.14, y: h * 0.28, width: w * 0.72, height: h * 0.18)
        ctx.fill(Path(roundedRect: paperRect, cornerRadius: max(1.0, h * 0.04)), with: .color(Color.white.opacity(0.95)))

        // Bright golden front flap
        let frontRect = CGRect(x: w * 0.06, y: h * 0.34, width: w * 0.88, height: h * 0.54)
        let frontPath = Path(roundedRect: frontRect, cornerRadius: max(1.5, h * 0.1))
        ctx.fill(frontPath, with: .color(frontGold))
        ctx.stroke(frontPath, with: .color(rimGold.opacity(0.65)), lineWidth: max(0.75, h * 0.04))

        // Subtle top sheen
        let sheenRect = CGRect(x: w * 0.10, y: h * 0.36, width: w * 0.80, height: max(1.0, h * 0.06))
        ctx.fill(Path(roundedRect: sheenRect, cornerRadius: 1), with: .color(highlight.opacity(0.7)))

        if withZipper {
            let zipX = w * 0.44
            let zipW = max(2.0, w * 0.12)
            let zipTrack = CGRect(x: zipX, y: h * 0.35, width: zipW, height: h * 0.51)
            ctx.fill(Path(zipTrack), with: .color(Color(red: 92/255, green: 98/255, blue: 108/255)))
            // Zipper teeth
            var y = h * 0.39
            while y < h * 0.81 {
                let tooth = CGRect(x: zipX + 0.5, y: y, width: max(1.0, zipW - 1.0), height: max(1.0, h * 0.045))
                ctx.fill(Path(tooth), with: .color(Color.white.opacity(0.85)))
                y += max(2.2, h * 0.095)
            }
        }
    }

    private func drawWindowsFile(ctx: inout GraphicsContext, w: CGFloat, h: CGFloat, kind: FileKind) {
        let sheetRect = CGRect(x: w * 0.16, y: h * 0.08, width: w * 0.68, height: h * 0.84)
        let corner = min(w, h) * 0.20

        // Dog-eared white document sheet
        var sheet = Path()
        sheet.move(to: CGPoint(x: sheetRect.minX + 1.5, y: sheetRect.minY))
        sheet.addLine(to: CGPoint(x: sheetRect.maxX - corner, y: sheetRect.minY))
        sheet.addLine(to: CGPoint(x: sheetRect.maxX, y: sheetRect.minY + corner))
        sheet.addLine(to: CGPoint(x: sheetRect.maxX, y: sheetRect.maxY - 1.5))
        sheet.addLine(to: CGPoint(x: sheetRect.minX + 1.5, y: sheetRect.maxY - 1.5))
        sheet.closeSubpath()

        ctx.fill(sheet, with: .color(Color(red: 248/255, green: 250/255, blue: 252/255)))
        ctx.stroke(sheet, with: .color(Color(red: 148/255, green: 163/255, blue: 184/255)), lineWidth: max(0.85, h * 0.05))

        // Folded top-right corner
        var fold = Path()
        fold.move(to: CGPoint(x: sheetRect.maxX - corner, y: sheetRect.minY))
        fold.addLine(to: CGPoint(x: sheetRect.maxX - corner, y: sheetRect.minY + corner))
        fold.addLine(to: CGPoint(x: sheetRect.maxX, y: sheetRect.minY + corner))
        fold.closeSubpath()
        ctx.fill(fold, with: .color(Color(red: 218/255, green: 226/255, blue: 236/255)))

        let accent: Color
        switch kind {
        case .document: accent = Color(red: 37/255, green: 99/255, blue: 235/255)
        case .code: accent = Color(red: 13/255, green: 148/255, blue: 136/255)
        case .markdown: accent = Color(red: 79/255, green: 70/255, blue: 229/255)
        case .image: accent = Color(red: 2/255, green: 132/255, blue: 199/255)
        case .video: accent = Color(red: 124/255, green: 58/255, blue: 237/255)
        case .audio: accent = Color(red: 217/255, green: 70/255, blue: 239/255)
        case .executable: accent = Color(red: 14/255, green: 116/255, blue: 214/255)
        case .directory, .archive, .other: accent = Color(red: 100/255, green: 116/255, blue: 139/255)
        }

        switch kind {
        case .video:
            // Play triangle inside sheet
            var tri = Path()
            tri.move(to: CGPoint(x: w * 0.40, y: h * 0.40))
            tri.addLine(to: CGPoint(x: w * 0.66, y: h * 0.54))
            tri.addLine(to: CGPoint(x: w * 0.40, y: h * 0.68))
            tri.closeSubpath()
            ctx.fill(tri, with: .color(accent))

        case .image:
            // Sky-blue photo frame + mountain silhouette
            let frameRect = CGRect(x: w * 0.25, y: h * 0.38, width: w * 0.50, height: h * 0.36)
            ctx.fill(Path(roundedRect: frameRect, cornerRadius: 1.5), with: .color(accent.opacity(0.22)))
            var mtn = Path()
            mtn.move(to: CGPoint(x: frameRect.minX, y: frameRect.maxY))
            mtn.addLine(to: CGPoint(x: frameRect.minX + frameRect.width * 0.38, y: frameRect.minY + frameRect.height * 0.32))
            mtn.addLine(to: CGPoint(x: frameRect.minX + frameRect.width * 0.64, y: frameRect.minY + frameRect.height * 0.62))
            mtn.addLine(to: CGPoint(x: frameRect.maxX, y: frameRect.minY + frameRect.height * 0.42))
            mtn.addLine(to: CGPoint(x: frameRect.maxX, y: frameRect.maxY))
            mtn.closeSubpath()
            ctx.fill(mtn, with: .color(accent))

        case .executable:
            // Windows app title bar strip
            let bar = CGRect(x: w * 0.24, y: h * 0.34, width: w * 0.52, height: h * 0.14)
            ctx.fill(Path(roundedRect: bar, cornerRadius: 1.0), with: .color(accent))
            let bodyRect = CGRect(x: w * 0.24, y: h * 0.51, width: w * 0.52, height: h * 0.26)
            ctx.stroke(Path(roundedRect: bodyRect, cornerRadius: 1.0), with: .color(accent.opacity(0.7)), lineWidth: max(0.8, h * 0.04))

        default:
            // Crisp Windows color-coded content bars
            let barH = max(1.2, h * 0.075)
            let bars: [(CGFloat, CGFloat)] = [(0.40, 0.46), (0.54, 0.46), (0.68, 0.32)]
            for (yFrac, wFrac) in bars {
                let r = CGRect(x: w * 0.27, y: h * yFrac, width: w * wFrac, height: barH)
                ctx.fill(Path(roundedRect: r, cornerRadius: 0.75), with: .color(accent.opacity(0.85)))
            }
        }
    }
}
