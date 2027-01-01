import SwiftUI

/// Native macOS Settings & Preferences modal (`⌘,`) with a 2-column System Settings layout:
/// General, Appearance & View (including Windows Explorer Icon Style), Preview, AI File Agent, and Shortcuts.
/// Strictly avoids `@State` (macOS CLT Swift 6 guardrail) by storing state on `ExplorerViewModel`.
public struct SettingsModalView: View {
    @ObservedObject var vm: ExplorerViewModel

    public init(vm: ExplorerViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { vm.closeSettings() }

            VStack(spacing: 0) {
                // Header
                HStack(spacing: 10) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.accent)
                    Text("Settings & Preferences")
                        .font(AppFonts.ui(15.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)

                    Spacer()

                    Text("⌘,")
                        .font(AppFonts.mono(11))
                        .foregroundStyle(p.textMuted)

                    Button("Done") {
                        vm.closeSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)
                    .controlSize(.small)
                    .help("Close Settings (Esc)")
                    .accessibilityLabel("Close Settings")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                Divider().overlay(p.border)

                // 2-column body: Left category rail + Right scrollable content
                HStack(spacing: 0) {
                    // Left navigation rail
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(SettingsCategory.allCases) { cat in
                            let active = vm.settingsCategory == cat
                            Button {
                                vm.settingsCategory = cat
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: cat.sfSymbol)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(active ? p.accent : p.textSecondary)
                                        .frame(width: 16)
                                    Text(cat.label)
                                        .font(AppFonts.ui(12.5, weight: active ? .semibold : .regular))
                                        .foregroundStyle(active ? p.textPrimary : p.textSecondary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                        .fill(active ? p.bgSelected : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .frame(width: 184)
                    .background(p.bgToolbar.opacity(0.6))

                    Divider().overlay(p.border)

                    // Right scrollable content pane
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 14) {
                            switch vm.settingsCategory {
                            case .general:
                                generalSection(palette: p)
                            case .appearance:
                                appearanceSection(palette: p)
                            case .preview:
                                previewSection(palette: p)
                            case .aiAgent:
                                aiSection(palette: p)
                            case .shortcuts:
                                shortcutsSection(palette: p)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 720, height: 520)
            .liquidGlassRounded(AppRadius.modal, interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
        }
    }

    // MARK: - General

    @ViewBuilder
    private func generalSection(palette p: Palette) -> some View {
        sectionTitle("Startup & Defaults", palette: p)
        settingsCard(palette: p) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(
                    get: { vm.defaultShowHidden },
                    set: { vm.setDefaultShowHidden($0) }
                )) {
                    Text("Show hidden files & dotfiles by default on launch")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                Toggle(isOn: Binding(
                    get: { vm.defaultShowPreviewPane },
                    set: { vm.setDefaultShowPreviewPane($0) }
                )) {
                    Text("Open right Preview Pane automatically on launch")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                Divider().overlay(p.border)

                Toggle(isOn: Binding(
                    get: { vm.showFolderTree },
                    set: { _ in vm.toggleFolderTreeSection() }
                )) {
                    Text("Show Windows-style Navigation Folder Tree in Sidebar")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                Toggle(isOn: Binding(
                    get: { vm.showTagsSection },
                    set: { _ in vm.toggleTagsSection() }
                )) {
                    Text("Show Finder Tags section in Sidebar")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }
            }
        }

        sectionTitle("Search Indexer (Everything-Style)", palette: p)
        settingsCard(palette: p) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mode: \(vm.indexMode.rawValue)")
                        .font(AppFonts.ui(12.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text("\(vm.indexedCount.formatted()) items indexed")
                        .font(AppFonts.mono(11))
                        .foregroundStyle(p.textMuted)
                }
                Spacer()
                Button("Re-index Now") {
                    vm.reindexAllFromSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }

        sectionTitle("Configuration & Storage", palette: p)
        settingsCard(palette: p) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Application Support Folder")
                        .font(AppFonts.ui(12, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text(vm.userStore.configDirectoryURL?.path ?? "~/Library/Application Support/MacExplorer")
                        .font(AppFonts.mono(11))
                        .foregroundStyle(p.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if let configURL = vm.userStore.configDirectoryURL {
                    Button("Open Config Folder") {
                        vm.closeSettings()
                        vm.navigate(to: configURL)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Appearance & View

    @ViewBuilder
    private func appearanceSection(palette p: Palette) -> some View {
        sectionTitle("Theme", palette: p)
        settingsCard(palette: p) {
            Picker("Appearance", selection: Binding(
                get: { vm.themeMode },
                set: { vm.setTheme($0) }
            )) {
                ForEach(ThemeMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }

        sectionTitle("File & Folder Icon Style", palette: p)
        settingsCard(palette: p) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(IconStyle.allCases, id: \.self) { style in
                    let selected = vm.iconStyle == style
                    Button {
                        vm.setIconStyle(style)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 14))
                                .foregroundStyle(selected ? p.accent : p.textMuted)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(style.label)
                                    .font(AppFonts.ui(12.5, weight: .semibold))
                                    .foregroundStyle(p.textPrimary)
                                Text(style.subtitle)
                                    .font(AppFonts.ui(11))
                                    .foregroundStyle(p.textMuted)
                            }

                            Spacer()

                            // Live 5-icon preview strip (Folder, Document, Image, ZIP, Video)
                            HStack(spacing: 6) {
                                iconPreviewGlyph(style: style, isDir: true, kind: .directory, palette: p)
                                iconPreviewGlyph(style: style, isDir: false, kind: .document, palette: p)
                                iconPreviewGlyph(style: style, isDir: false, kind: .image, palette: p)
                                iconPreviewGlyph(style: style, isDir: false, kind: .archive, palette: p)
                                iconPreviewGlyph(style: style, isDir: false, kind: .video, palette: p)
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                .fill(selected ? p.bgSelected : p.bgCanvas.opacity(0.6))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                .stroke(selected ? p.accent : p.borderControl, lineWidth: selected ? 1.2 : 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        sectionTitle("UI Text Size & Grid Thumbnails", palette: p)
        settingsCard(palette: p) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Interface Text Scale")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Button("A−") { vm.decreaseUIFontSize() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(vm.uiFontOffset <= -2.0)
                    Button(vm.uiFontOffsetLabel) { vm.resetUIFontSize() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("A+") { vm.increaseUIFontSize() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(vm.uiFontOffset >= 4.0)
                }

                Divider().overlay(p.border)

                HStack {
                    Text("Grid Thumbnail Size")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Slider(
                        value: Binding(
                            get: { vm.thumbnailSize },
                            set: { vm.setThumbnailSize($0) }
                        ),
                        in: ExplorerViewModel.thumbnailSizeRange
                    )
                    .frame(width: 140)
                    Text("\(Int(vm.thumbnailSize)) px")
                        .font(AppFonts.mono(11))
                        .foregroundStyle(p.textSecondary)
                        .frame(width: 46, alignment: .trailing)
                }
            }
        }

        sectionTitle("Active Tab View & Panes", palette: p)
        settingsCard(palette: p) {
            VStack(alignment: .leading, spacing: 10) {
                if let tab = vm.currentTab {
                    HStack {
                        Text("View Layout")
                            .font(AppFonts.ui(12.5))
                            .foregroundStyle(p.textPrimary)
                        Spacer()
                        Picker("Layout", selection: Binding(
                            get: { tab.viewMode },
                            set: { vm.setViewMode($0) }
                        )) {
                            ForEach(ViewMode.allCases, id: \.self) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 240)
                    }

                    Toggle(isOn: Binding(
                        get: { tab.showHidden },
                        set: { _ in vm.toggleHiddenFiles() }
                    )) {
                        Text("Show hidden files in current tab (⇧⌘.)")
                            .font(AppFonts.ui(12.5))
                            .foregroundStyle(p.textPrimary)
                    }
                }

                Toggle(isOn: Binding(
                    get: { vm.showSidebar },
                    set: { _ in vm.toggleSidebar() }
                )) {
                    Text("Show Sidebar (⌘⌥S)")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                Toggle(isOn: Binding(
                    get: { vm.showPreviewPane },
                    set: { _ in vm.togglePreviewPane() }
                )) {
                    Text("Show Preview Pane (⌥P)")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                Toggle(isOn: Binding(
                    get: { vm.showSplitPane },
                    set: { _ in vm.toggleSplitPane() }
                )) {
                    Text("Enable Dual-Pane Split View (⌘M)")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                Divider().overlay(p.border)

                Toggle(isOn: Binding(
                    get: { vm.showTabBar },
                    set: { _ in vm.toggleTabBar() }
                )) {
                    Text("Show Tab Bar (⌃⌘T)")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                Toggle(isOn: Binding(
                    get: { vm.showPathBar },
                    set: { _ in vm.togglePathBar() }
                )) {
                    Text("Show Path & Navigation Bar (⌥⌘P)")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                Toggle(isOn: Binding(
                    get: { vm.showStatusBar },
                    set: { _ in vm.toggleStatusBar() }
                )) {
                    Text("Show Status Bar (⌘/)")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                if vm.hasHiddenBars {
                    Button("Show All Bars") {
                        vm.showAllBars()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private func iconPreviewGlyph(style: IconStyle, isDir: Bool, kind: FileKind, palette p: Palette) -> some View {
        if style == .windowsExplorer {
            WindowsExplorerIconView(isDir: isDir, kind: kind, size: 20)
        } else {
            Image(systemName: kind.sfSymbol)
                .font(.system(size: 15))
                .foregroundStyle(p.color(for: kind))
                .frame(width: 20, height: 20)
        }
    }

    // MARK: - Preview

    @ViewBuilder
    private func previewSection(palette p: Palette) -> some View {
        sectionTitle("Preview & Quick Look", palette: p)
        settingsCard(palette: p) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Preview Text Size")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Slider(
                        value: $vm.previewTextScale,
                        in: ExplorerViewModel.previewTextScaleRange
                    )
                    .frame(width: 140)
                    Text("\(Int((vm.previewTextScale * 100).rounded()))%")
                        .font(AppFonts.mono(11))
                        .foregroundStyle(p.textSecondary)
                        .frame(width: 44, alignment: .trailing)
                    Button("Reset") {
                        vm.previewTextScale = 1.0
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(abs(vm.previewTextScale - 1.0) < 0.01)
                }

                Divider().overlay(p.border)

                Toggle(isOn: Binding(
                    get: { !vm.previewShowSource },
                    set: { vm.previewShowSource = !$0 }
                )) {
                    Text("Render HTML & Markdown as formatted pages (instead of raw source)")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }

                Toggle(isOn: $vm.previewShowHex) {
                    Text("Show 4 KB Hex Inspector for unsupported binary files")
                        .font(AppFonts.ui(12.5))
                        .foregroundStyle(p.textPrimary)
                }
            }
        }
    }

    // MARK: - AI File Agent

    @ViewBuilder
    private func aiSection(palette p: Palette) -> some View {
        sectionTitle("AI File Assistant Provider", palette: p)
        settingsCard(palette: p) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Provider", selection: $vm.aiConfig.provider) {
                    ForEach(AIProvider.allCases, id: \.self) { provider in
                        Text(provider.label).tag(provider)
                    }
                }
                .pickerStyle(.segmented)

                switch vm.aiConfig.provider {
                case .appleIntelligence:
                    Text("Runs 100% on-device via Apple Silicon Neural Engine (FoundationModels). Free, private, zero API key required.")
                        .font(AppFonts.ui(11.5))
                        .foregroundStyle(p.textSecondary)

                case .gemini:
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Gemini API Key (saved in macOS Keychain)")
                            .font(AppFonts.ui(11, weight: .semibold))
                            .foregroundStyle(p.textSecondary)
                        SecureField("AIza… (or uses GEMINI_API_KEY env)", text: $vm.aiGeminiKeyDraft)
                            .textFieldStyle(.roundedBorder)

                        Text("Gemini Model")
                            .font(AppFonts.ui(11, weight: .semibold))
                            .foregroundStyle(p.textSecondary)
                        TextField("gemini-2.5-flash", text: $vm.aiConfig.geminiModel)
                            .textFieldStyle(.roundedBorder)
                    }

                case .localOpenAI:
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Local OpenAI-Compatible Endpoint (Ollama / LM Studio / MLX)")
                                .font(AppFonts.ui(11, weight: .semibold))
                                .foregroundStyle(p.textSecondary)
                            Spacer()
                            Button {
                                vm.detectLocalAIModels()
                            } label: {
                                Label(vm.detectingLocalAI ? "Scanning…" : "Detect Local", systemImage: "antenna.radiowaves.left.and.right")
                                    .font(AppFonts.ui(10.5, weight: .semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(vm.detectingLocalAI)
                        }

                        TextField("http://127.0.0.1:11434/v1/chat/completions", text: $vm.aiConfig.localEndpoint)
                            .textFieldStyle(.roundedBorder)

                        Text("Model Name")
                            .font(AppFonts.ui(11, weight: .semibold))
                            .foregroundStyle(p.textSecondary)
                        TextField("qwen3", text: $vm.aiConfig.localModel)
                            .textFieldStyle(.roundedBorder)

                        if !vm.discoveredLocalModels.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(vm.discoveredLocalModels) { found in
                                        Button {
                                            vm.aiConfig.localEndpoint = found.endpoint
                                            vm.aiConfig.localModel = found.model
                                        } label: {
                                            Text("\(found.runtimeLabel): \(found.model)")
                                                .font(AppFonts.mono(10.5))
                                                .foregroundStyle(p.textPrimary)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(Capsule().fill(p.bgCanvas))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button("Save AI Settings") {
                        vm.saveAISettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Shortcuts

    @ViewBuilder
    private func shortcutsSection(palette p: Palette) -> some View {
        sectionTitle("Keyboard Shortcuts", palette: p)
        settingsCard(palette: p) {
            VStack(alignment: .leading, spacing: 6) {
                shortcutRow("⌘ ,", "Open Settings & Preferences", palette: p)
                shortcutRow("⌘ K", "Instant Everything Search (Folder / Mac / Content)", palette: p)
                shortcutRow("⇧⌘K / ⌘I", "AI File Assistant", palette: p)
                shortcutRow("Space", "Quick Look Preview", palette: p)
                shortcutRow("⌘1 / ⌘2 / ⌘3", "Details / Grid / Miller Columns View", palette: p)
                shortcutRow("⌘ M", "Toggle Dual-Pane Split View & Folder Diff", palette: p)
                shortcutRow("⌥ P", "Toggle Right Preview Pane", palette: p)
                shortcutRow("⌘⌥ S", "Toggle Sidebar", palette: p)
                shortcutRow("⇧⌘ .", "Toggle Hidden Files", palette: p)
                shortcutRow("⇧⌘ D", "Cycle Appearance (Auto / Dark / Light)", palette: p)
                shortcutRow("⌘⌥ + / − / 0", "Increase / Decrease / Reset UI Text Size", palette: p)
                shortcutRow("⌘ + Scroll", "Resize Grid & Photos Thumbnails", palette: p)
                shortcutRow("⇧⌘ S", "Storage Breakdown & Duplicate Finder", palette: p)
                shortcutRow("⇧⌘ R", "Batch Rename Selected", palette: p)
                shortcutRow("⌘ T / ⌘ W", "New Tab / Close Tab", palette: p)
                shortcutRow("⌘ L", "Edit Path / Address Bar", palette: p)
                shortcutRow("⌘⌥ T", "Open Terminal Here", palette: p)
            }
        }
    }

    private func shortcutRow(_ keys: String, _ desc: String, palette p: Palette) -> some View {
        HStack(spacing: 12) {
            Text(keys)
                .font(AppFonts.mono(11, weight: .semibold))
                .foregroundStyle(p.accent)
                .frame(width: 112, alignment: .leading)
            Text(desc)
                .font(AppFonts.ui(12))
                .foregroundStyle(p.textSecondary)
            Spacer()
        }
        .padding(.vertical, 2)
    }

    // MARK: - Helpers

    private func sectionTitle(_ title: String, palette p: Palette) -> some View {
        Text(title)
            .font(AppFonts.ui(12.5, weight: .bold))
            .foregroundStyle(p.textPrimary)
    }

    private func settingsCard<Content: View>(palette p: Palette, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                    .fill(p.bgCard.opacity(0.8))
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                    .stroke(p.border, lineWidth: 1)
            )
    }
}
