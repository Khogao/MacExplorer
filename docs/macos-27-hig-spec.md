# Apple macOS 27 (Liquid Glass) — GUI / UI Design & Implementation Spec

> Reference specification for **MacExplorer**, synthesized from Apple Human Interface Guidelines (HIG) for macOS 26/27 (**Liquid Glass**) and verified directly against the installed `MacOSX27.3.sdk` (`SwiftUICore.swiftinterface` & `SwiftUI.swiftinterface`).

---

## 1. Architectural Layering: Functional Layer vs. Content Layer

Apple's macOS 26/27 design system separates every window into two distinct visual planes:

| Plane | Role | Material / Surface | Examples in MacExplorer |
|---|---|---|---|
| **Functional / Navigation Layer** | Floats *above* content; reacts dynamically to pointer hover, clicks, and underlying color | **Liquid Glass** (`.glassEffect(.regular.interactive(), in: ...)` & `GlassEffectContainer`) + Sidebar Vibrancy (`NSVisualEffectView` / `.ultraThinMaterial`) | Toolbar button clusters, View Mode switcher, `⌘K` Search pill, Tab pills, Sidebar, Floating Quick Look / Search overlays, Toast pill |
| **Content Layer** | Primary workspace where users read, scan, and act on files | **Semantic Flat System Surfaces** (`NSColor.textBackgroundColor`, `NSColor.controlBackgroundColor`, `NSColor.windowBackgroundColor`) | Details file table, Icon Grid, Miller Columns, Preview content area |

### Core HIG Rules
1. **Never put Liquid Glass on content**: Lists, tables, file rows, and text blocks stay crisp and flat underneath so legibility and visual hierarchy remain effortless.
2. **Avoid glass-on-glass stacking**: Group sibling floating controls inside a `GlassEffectContainer(spacing:)` so SwiftUI merges and refracts them in a single optical pass.
3. **Concentric Geometry**: Nested corner radii follow concentric curvature (`12pt` modal/window containers -> `8pt` inputs/cards -> `6pt` rows/pills; `.capsule` for floating toolbars & search triggers).
4. **Accessibility (Reduce Transparency & Increase Contrast)**: Never rely solely on translucency for separation; pair glass/vibrancy with semantic `NSColor.separatorColor` hairlines and adaptive `NSColor.labelColor` text.

---

## 2. Semantic System Color System (macOS 27 Native)

Instead of hardcoded hex themes, MacExplorer binds directly to dynamic `NSColor` / SwiftUI system tokens so it automatically adapts to:
- **System Appearance** (`System` default, plus manual `Light` / `Dark` override)
- **User System Accent Color** (System Settings → Appearance → Accent Color, including Multicolor / Graphite / Blue / Orange / etc.)
- **Wallpaper Tinting** & **Increased Contrast**

### Semantic Token Mapping
| Role | macOS 27 Native API | Behavior |
|---|---|---|
| Primary Canvas (List/Grid/Preview) | `Color(nsColor: .textBackgroundColor)` | Crisp pure/elevated surface in Light & Dark |
| Window / Chrome Base | `Color(nsColor: .windowBackgroundColor)` | Native macOS window chrome tone |
| Sidebar Surface | Native `NSVisualEffectView` (`.sidebar`, `.behindWindow`) | Translucent desktop-tinted sidebar vibrancy |
| Toolbar / Header Bar | `.bar` / `.ultraThinMaterial` + Liquid Glass controls | Floats cleanly above scrolled content |
| Card / Elevated Surface | `Color(nsColor: .controlBackgroundColor)` | Adaptive control fill |
| Hover Fill | `Color(nsColor: .unemphasizedSelectedContentBackgroundColor).opacity(0.55)` | Subtle system hover |
| Active Selection Fill | `Color.accentColor.opacity(0.18)` + `Color.accentColor` border/tint | Follows user's macOS System Accent |
| Hairline Separator | `Color(nsColor: .separatorColor)` | Adaptive 1px hairline |
| Primary Text | `Color(nsColor: .labelColor)` | High-contrast system label |
| Secondary Text | `Color(nsColor: .secondaryLabelColor)` | Metadata, dates, extensions |
| Muted / Tertiary Text | `Color(nsColor: .tertiaryLabelColor)` | Placeholders, section headers |
| Semantic Accent | `Color.accentColor` | Matches macOS System Settings Accent |
| Folder Icon | `Color(nsColor: .systemCyan)` / `Color(nsColor: .systemBlue)` | Classic macOS Finder folder blue |
| Code / Archive / Image / Media / Doc | `NSColor.systemTeal`, `.systemOrange`, `.systemPurple`, `.systemPink`, `.systemIndigo`, `.systemGreen`, `.systemRed` | Full macOS dynamic system palette |

---

## 3. Typography & Iconography

- **UI Font**: **SF Pro** (`Font.system(size:weight:design:.default)`) — native macOS optical sizing, kerning, and Vietnamese diacritic rendering.
- **Monospace / Tabular Data**: **SF Mono** (`Font.system(size:weight:design:.monospaced).monospacedDigit()`) for file sizes, dates, hex dumps, line numbers, and keyboard badges.
- **Iconography**: **SF Symbols** matched to text weight and optical scale.

---

## 4. Verified `MacOSX27.3.sdk` Liquid Glass SwiftUI APIs

Verified in `/Library/Developer/CommandLineTools/SDKs/MacOSX27.3.sdk`:
```swift
@available(macOS 26.0, *)
public struct Glass: Equatable, Sendable {
    public static var regular: Glass
    public static var clear: Glass
    public static var identity: Glass
    public func tint(_ color: Color?) -> Glass
    public func interactive(_ isEnabled: Bool = true) -> Glass
}

@available(macOS 26.0, *)
extension View {
    public func glassEffect(_ glass: Glass = .regular, in shape: some Shape = DefaultGlassEffectShape()) -> some View
    public func backgroundExtensionEffect(isEnabled: Bool = true) -> some View
}

@available(macOS 26.0, *)
public struct GlassEffectContainer<Content: View>: View {
    public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content)
}
```

### Safe Availability Helper Pattern
Because `Package.swift` targets `.macOS(.v14)` for broad compatibility while compiling against `MacOSX27.3.sdk`, we wrap Liquid Glass modifiers in `#available(macOS 26.0, *)` helpers:
- On **macOS 26/27+**: renders genuine real-time **Liquid Glass** (`.glassEffect(.regular.interactive(), in: ...)` + `GlassEffectContainer`).
- On **macOS 14–15**: gracefully falls back to `.regularMaterial` + hairline stroke.
