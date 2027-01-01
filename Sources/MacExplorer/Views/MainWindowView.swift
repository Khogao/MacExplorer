import SwiftUI

public struct MainWindowView: View {
    @ObservedObject var vm: ExplorerViewModel
    @FocusState private var addressFieldFocused: Bool
    @FocusState private var newFolderFieldFocused: Bool
    @StateObject private var sidebarResize = PreviewResizeBox()
    @StateObject private var dualPaneResize = PreviewResizeBox()
    @StateObject private var previewResize = PreviewResizeBox()

    public init(vm: ExplorerViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        ZStack {
            VStack(spacing: 0) {
                if vm.showTabBar {
                    tabBar(palette: p)
                        .contextMenu {
                            BarsVisibilityMenuItems(vm: vm)
                        }
                }
                if vm.showPathBar {
                    toolbar(palette: p)
                        .contextMenu {
                            BarsVisibilityMenuItems(vm: vm)
                        }
                }

                // Main multi-pane content with independent Sidebar, Dual-Pane & Preview splitters (0px drift on sibling panes)
                GeometryReader { geo in
                    let maxSidebarW = min(340, max(200, geo.size.width * 0.30))
                    let clampedSidebarW = vm.showSidebar ? min(max(vm.sidebarWidth, 180), maxSidebarW) : 0
                    let reservedLeft = vm.showSidebar ? (clampedSidebarW + 10) : 0
                    let reservedCenter: CGFloat = vm.showSplitPane ? 460 : 280
                    let maxPreviewW = max(260, min(geo.size.width * 0.72, geo.size.width - reservedLeft - reservedCenter))
                    let clampedPreviewW = vm.showPreviewPane ? min(max(vm.previewPaneWidth, 260), maxPreviewW) : 0
                    let reservedRight = vm.showPreviewPane ? (clampedPreviewW + 10) : 0
                    let centerAvailW = max(260, geo.size.width - reservedLeft - reservedRight)

                    HStack(spacing: 0) {
                        if vm.showSidebar {
                            SidebarView(vm: vm)
                                .frame(width: clampedSidebarW)
                                .frame(maxHeight: .infinity)
                                .overlay(
                                    Rectangle()
                                        .stroke(
                                            vm.showsAccentBorder(for: .sidebar) ? p.accent : Color.clear,
                                            lineWidth: 1.5
                                        )
                                        .allowsHitTesting(false)
                                )
                                .simultaneousGesture(
                                    TapGesture().onEnded { vm.setActivePane(.sidebar) }
                                )

                            paneResizeHandle(
                                box: sidebarResize,
                                palette: p,
                                currentWidth: clampedSidebarW,
                                label: "Resize Sidebar",
                                help: "Drag to resize Sidebar (Double-click to reset)",
                                onChange: { start, delta in
                                    vm.setSidebarWidth(start + delta, maxWidth: maxSidebarW, persist: false)
                                },
                                onEnd: {
                                    vm.persistSidebarWidth()
                                },
                                onReset: {
                                    vm.resetSidebarWidth()
                                }
                            )
                        }

                        if vm.showSplitPane {
                            let usableDualW = max(440, centerAvailW - 10)
                            let minPaneW: CGFloat = 220
                            let maxLeftW = max(minPaneW, usableDualW - minPaneW)
                            let leftW = min(max(usableDualW * vm.splitPaneRatio, minPaneW), maxLeftW)
                            let rightW = max(minPaneW, usableDualW - leftW)

                            HStack(spacing: 0) {
                                VStack(spacing: 0) {
                                    if vm.currentTab?.isPhotosLibrary == true {
                                        PhotoLibraryView(vm: vm)
                                    } else {
                                        if let roDrive = vm.activeReadOnlyNTFSDrive {
                                            ntfsReadOnlyBanner(drive: roDrive, palette: p)
                                        }
                                        FileTableView(vm: vm)
                                    }
                                }
                                .frame(width: leftW)
                                .frame(maxHeight: .infinity)
                                .overlay(
                                    Rectangle()
                                        .stroke(
                                            vm.showsAccentBorder(for: .primary) ? p.accent : Color.clear,
                                            lineWidth: 1.5
                                        )
                                        .allowsHitTesting(false)
                                )
                                .simultaneousGesture(
                                    TapGesture().onEnded { vm.setActivePane(.primary) }
                                )

                                paneResizeHandle(
                                    box: dualPaneResize,
                                    palette: p,
                                    currentWidth: leftW,
                                    label: "Resize Dual-Pane Split",
                                    help: "Drag to rebalance Left and Right panes (Double-click to reset 50/50)",
                                    onChange: { start, delta in
                                        let nextLeft = min(max(start + delta, minPaneW), maxLeftW)
                                        vm.setSplitPaneRatio(nextLeft / usableDualW, persist: false)
                                    },
                                    onEnd: {
                                        vm.persistSplitPaneRatio()
                                    },
                                    onReset: {
                                        vm.resetSplitPaneRatio()
                                    }
                                )

                                DualPaneSecondaryView(vm: vm)
                                    .frame(width: rightW)
                                    .frame(maxHeight: .infinity)
                                    .overlay(
                                        Rectangle()
                                            .stroke(
                                                vm.showsAccentBorder(for: .secondary) ? p.accent : Color.clear,
                                                lineWidth: 1.5
                                            )
                                            .allowsHitTesting(false)
                                    )
                                    .simultaneousGesture(
                                        TapGesture().onEnded { vm.setActivePane(.secondary) }
                                    )
                            }
                            .frame(width: centerAvailW)
                            .frame(maxHeight: .infinity)
                        } else {
                            VStack(spacing: 0) {
                                if vm.currentTab?.isPhotosLibrary == true {
                                    PhotoLibraryView(vm: vm)
                                } else {
                                    if let roDrive = vm.activeReadOnlyNTFSDrive {
                                        ntfsReadOnlyBanner(drive: roDrive, palette: p)
                                    }
                                    FileTableView(vm: vm)
                                }
                            }
                            .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity)
                            .simultaneousGesture(
                                TapGesture().onEnded { vm.setActivePane(.primary) }
                            )
                        }

                        if vm.showPreviewPane {
                            paneResizeHandle(
                                box: previewResize,
                                palette: p,
                                currentWidth: clampedPreviewW,
                                label: "Resize Preview Panel",
                                help: "Drag to resize Preview Panel (Double-click to reset)",
                                onChange: { start, delta in
                                    vm.setPreviewPaneWidth(start - delta, maxWidth: maxPreviewW, persist: false)
                                },
                                onEnd: {
                                    vm.persistPreviewPaneWidth()
                                },
                                onReset: {
                                    vm.resetPreviewPaneWidth()
                                }
                            )

                            Group {
                                if vm.quickLookOpen {
                                    p.bgCanvas
                                } else {
                                    PreviewPaneView(vm: vm, isModal: false)
                                }
                            }
                            .frame(width: clampedPreviewW)
                            .frame(maxHeight: .infinity)
                            .overlay(
                                Rectangle()
                                    .stroke(
                                        vm.showsAccentBorder(for: .preview) ? p.accent : Color.clear,
                                        lineWidth: 1.5
                                    )
                                    .allowsHitTesting(false)
                            )
                            .simultaneousGesture(
                                TapGesture().onEnded { vm.setActivePane(.preview) }
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if vm.showStatusBar {
                    statusBar(palette: p)
                        .contextMenu {
                            BarsVisibilityMenuItems(vm: vm)
                        }
                }
            }
            .background(p.bgCanvas)

            // Floating Transfer Queue HUD (bottom-right, above status bar, below modal dialogs)
            if !vm.transferJobs.isEmpty {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        TransferQueueHUDView(vm: vm)
                    }
                }
                .padding(.trailing, 14)
                .padding(.bottom, 40)
                .allowsHitTesting(true)
            }

            // Space Quick Look Modal
            if vm.quickLookOpen {
                QuickLookModalOverlay(vm: vm)
            }

            // Cmd+K Instant Everything Search Overlay
            if vm.searchOverlayOpen {
                SearchOverlayView(vm: vm)
            }

            // Cmd+Shift+K AI File Assistant Overlay
            if vm.aiModalOpen {
                AIOverlayView(vm: vm)
            }

            if vm.aiSettingsOpen {
                AISettingsModalView(vm: vm)
            }

            if vm.settingsModalOpen {
                SettingsModalView(vm: vm)
            }

            // Modals
            if vm.newFolderModalOpen {
                newFolderModal(palette: p)
            }

            if vm.connectNASModalOpen {
                ConnectNASModalView(vm: vm)
            }

            if let paths = vm.confirmPermDeletePaths {
                confirmDeleteModal(paths: paths, palette: p)
            }

            if let props = vm.propertiesModal {
                propertiesModalView(props: props, palette: p)
            }

            if let ntfsDrive = vm.ntfsSetupModalDrive {
                ntfsSetupModal(drive: ntfsDrive, palette: p)
            }

            if let part = vm.linuxMountPrompt {
                linuxMountModal(partition: part, palette: p)
            }

            if vm.storageModalOpen {
                StorageBreakdownModalView(vm: vm)
            }

            if vm.batchRenameModalOpen {
                BatchRenameModalView(vm: vm)
            }

            if let conflict = vm.activeTransferConflict {
                TransferConflictModalView(vm: vm, prompt: conflict)
                    .id(conflict.id)
            }

            // Toast notification (shifts to bottom-leading when Transfer HUD is visible so they never collide)
            if let toast = vm.toast {
                VStack {
                    Spacer()
                    HStack {
                        if vm.transferJobs.isEmpty { Spacer() }
                        HStack(spacing: 8) {
                            Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(toast.isError ? p.danger : p.success)
                            Text(toast.text)
                                .font(AppFonts.ui(12.5, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .liquidGlassCapsule(interactive: false)
                        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                        Spacer()
                    }
                    .padding(.leading, vm.transferJobs.isEmpty ? 0 : 16)
                    .padding(.bottom, 40)
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .preferredColorScheme(vm.themeMode.colorScheme)
    }

    // MARK: - Tab Bar

    private func tabBar(palette p: Palette) -> some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(vm.tabs.enumerated()), id: \.element.id) { idx, tab in
                        let active = idx == vm.activeTabIndex
                        HStack(spacing: 6) {
                            if vm.iconStyle == .windowsExplorer {
                                WindowsExplorerIconView(isDir: true, kind: .directory, size: 13)
                                    .opacity(active ? 1.0 : 0.72)
                            } else {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(active ? p.accent : p.folder.opacity(0.75))
                            }
                            Text(tab.title)
                                .font(AppFonts.ui(12, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? p.textPrimary : p.textSecondary)
                                .lineLimit(1)
                                .frame(maxWidth: 150, alignment: .leading)

                            if vm.tabs.count > 1 {
                                Button {
                                    vm.closeTab(index: idx)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(p.textMuted)
                                        .padding(3)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Close tab \(tab.title)")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(active ? p.bgCard : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(active ? p.borderControl.opacity(0.5) : Color.clear, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { vm.selectTab(index: idx) }
                    }

                    Button {
                        vm.openNewTab()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.textSecondary)
                            .frame(width: 24, height: 24)
                            .background(RoundedRectangle(cornerRadius: 6).fill(p.bgCard.opacity(0.6)))
                    }
                    .buttonStyle(.plain)
                    .help("New Tab (⌘T)")
                    .accessibilityLabel("New Tab")
                }
            }

            Spacer()

            // Quick toolbar toggles on right side of tab bar (Liquid Glass control group)
            AdaptiveGlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    // View Mode switcher
                    if let tab = vm.currentTab {
                        HStack(spacing: 2) {
                            ForEach(ViewMode.allCases, id: \.self) { mode in
                                let selected = tab.viewMode == mode
                                Button {
                                    vm.setViewMode(mode)
                                } label: {
                                    Image(systemName: mode.sfSymbol)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(selected ? p.accent : p.textSecondary)
                                        .frame(width: 26, height: 22)
                                        .background(Capsule().fill(selected ? p.bgSelected : Color.clear))
                                }
                                .buttonStyle(.plain)
                                .help("\(mode.rawValue) View")
                                .accessibilityLabel("\(mode.rawValue) View")
                            }
                        }
                        .padding(3)
                        .liquidGlassCapsule(interactive: true)
                    }

                    Rectangle()
                        .fill(p.border.opacity(0.8))
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 1)

                    iconToggleButton(
                        symbol: "sidebar.left",
                        active: vm.showSidebar,
                        palette: p,
                        help: "Toggle Sidebar (⌘⌥S)"
                    ) {
                        vm.toggleSidebar()
                    }

                    iconToggleButton(
                        symbol: "rectangle.split.2x1",
                        active: vm.showSplitPane,
                        palette: p,
                        help: "Toggle Dual-Pane Split View (⌘M)"
                    ) {
                        vm.toggleSplitPane()
                    }

                    iconToggleButton(
                        symbol: "sidebar.right",
                        active: vm.showPreviewPane,
                        palette: p,
                        help: "Toggle Preview Pane (⌥P)"
                    ) {
                        vm.togglePreviewPane()
                    }

                    iconToggleButton(
                        symbol: "chart.pie",
                        active: vm.storageModalOpen,
                        palette: p,
                        help: "Storage Breakdown (⇧⌘S)"
                    ) {
                        vm.openStorageBreakdown()
                    }

                    Rectangle()
                        .fill(p.border.opacity(0.8))
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 1)

                    // Dynamic UI Text Size control (A- / A+)
                    HStack(spacing: 1) {
                        Button {
                            vm.decreaseUIFontSize()
                        } label: {
                            Text("A-")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(vm.uiFontOffset <= -2.0 ? p.textMuted.opacity(0.45) : p.textSecondary)
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.uiFontOffset <= -2.0)
                        .help("Decrease UI Text Size (\(vm.uiFontOffsetLabel)) — ⌘⌥-")
                        .accessibilityLabel("Decrease UI Text Size")

                        Button {
                            vm.resetUIFontSize()
                        } label: {
                            Image(systemName: "textformat.size")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(vm.uiFontOffset != 0 ? p.accent : p.textMuted)
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Reset UI Text Size (Current: \(vm.uiFontOffsetLabel)) — ⌘⌥0")
                        .accessibilityLabel("Reset UI Text Size")

                        Button {
                            vm.increaseUIFontSize()
                        } label: {
                            Text("A+")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(vm.uiFontOffset >= 4.0 ? p.textMuted.opacity(0.45) : p.textSecondary)
                                .frame(width: 24, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.uiFontOffset >= 4.0)
                        .help("Increase UI Text Size (\(vm.uiFontOffsetLabel)) — ⌘⌥+")
                        .accessibilityLabel("Increase UI Text Size")
                    }
                    .padding(.horizontal, 2)
                    .frame(height: 24)
                    .liquidGlassCapsule(interactive: true, tint: nil)
                    .fixedSize()

                    Button {
                        vm.toggleTheme()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: vm.themeMode.sfSymbol)
                                .font(.system(size: 11.5, weight: .medium))
                            Text(vm.themeMode.shortLabel)
                                .font(AppFonts.ui(11, weight: .medium))
                        }
                        .foregroundStyle(p.textSecondary)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .liquidGlassCapsule(interactive: true, tint: nil)
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("Switch Appearance: Auto / Dark / Light (⌘⇧D)")
                    .accessibilityLabel("Appearance: \(vm.themeMode.label)")

                    if !vm.aiUndoStack.isEmpty {
                        iconToggleButton(
                            symbol: "arrow.uturn.backward",
                            active: false,
                            palette: p,
                            help: "Undo Last Action (⌘Z)"
                        ) {
                            vm.undoLastAIBatch()
                        }
                    }

                    iconToggleButton(
                        symbol: "terminal",
                        active: false,
                        palette: p,
                        help: "Open Terminal Here (⌘⌥T)"
                    ) {
                        vm.openTerminalHere()
                    }

                    iconToggleButton(
                        symbol: "gearshape",
                        active: vm.settingsModalOpen,
                        palette: p,
                        help: "Settings & Preferences (⌘,)"
                    ) {
                        vm.settingsModalOpen.toggle()
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(p.border).frame(height: 1)
        }
    }

    // MARK: - Navigation & Breadcrumb Toolbar

    private func toolbar(palette p: Palette) -> some View {
        HStack(spacing: 8) {
            // Back / Forward / Up / Reload (Liquid Glass capsule cluster)
            AdaptiveGlassGroup(spacing: 4) {
                HStack(spacing: 2) {
                    navButton("chevron.left", enabled: vm.currentTab?.canGoBack ?? false, palette: p, help: "Back (⌘[)") {
                        vm.goBack()
                    }
                    navButton("chevron.right", enabled: vm.currentTab?.canGoForward ?? false, palette: p, help: "Forward (⌘])") {
                        vm.goForward()
                    }
                    navButton("chevron.up", enabled: vm.currentTab?.canGoUp ?? false, palette: p, help: "Up (⌘↑)") {
                        vm.goUp()
                    }
                    navButton("arrow.clockwise", enabled: true, palette: p, help: "Reload (⌘R)") {
                        vm.reload()
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .liquidGlassCapsule(interactive: true)
            }

            // Breadcrumbs or Editable Address Bar
            if vm.editingAddress {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.accent)
                    TextField("Path or smb://, nfs://, https://server/share", text: $vm.addressDraft)
                        .textFieldStyle(.plain)
                        .font(AppFonts.mono(12))
                        .foregroundStyle(p.textPrimary)
                        .focused($addressFieldFocused)
                        .onSubmit { vm.commitAddressBar() }
                        .onExitCommand { vm.editingAddress = false }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCanvas))
                .overlay(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).stroke(p.accent, lineWidth: 1.2))
                .onAppear { addressFieldFocused = true }
            } else {
                HStack(spacing: 4) {
                    if vm.currentTab?.isPhotosLibrary == true {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.image)
                        Text("Photos Library  ›  \(vm.photoFilter.label)")
                            .font(AppFonts.ui(12, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Spacer()
                    } else if let tag = vm.activeTagView {
                        Circle().fill(tag.color).frame(width: 8, height: 8)
                        Text("Tag: \(tag.label)")
                            .font(AppFonts.ui(12, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Spacer()
                    } else if let dir = vm.currentTab?.currentDir {
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 3) {
                                    let segs = breadcrumbSegments(for: dir)
                                    ForEach(Array(segs.enumerated()), id: \.offset) { idx, seg in
                                        Button {
                                            vm.navigate(to: seg.1)
                                        } label: {
                                            Text(seg.0)
                                                .font(AppFonts.ui(12, weight: idx == segs.count - 1 ? .semibold : .regular))
                                                .foregroundStyle(idx == segs.count - 1 ? p.textPrimary : p.textSecondary)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(RoundedRectangle(cornerRadius: 4).fill(Color.clear))
                                        }
                                        .buttonStyle(.plain)
                                        .id(idx)

                                        if idx < segs.count - 1 {
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(p.textMuted)
                                        }
                                    }
                                }
                            }
                            .onAppear {
                                let lastIdx = max(0, breadcrumbSegments(for: dir).count - 1)
                                proxy.scrollTo(lastIdx, anchor: .trailing)
                            }
                            .onChange(of: dir) { _, newDir in
                                let lastIdx = max(0, breadcrumbSegments(for: newDir).count - 1)
                                withAnimation(.easeOut(duration: 0.15)) {
                                    proxy.scrollTo(lastIdx, anchor: .trailing)
                                }
                            }
                        }
                        Spacer(minLength: 4)
                    }

                    Button {
                        vm.startEditingAddress()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help("Edit Path (⌘L)")
                    .accessibilityLabel("Edit Path")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCanvas))
                .overlay(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).stroke(p.border, lineWidth: 1))
                .onTapGesture(count: 2) {
                    vm.startEditingAddress()
                }
            }

            // Inline Folder Filter
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
                TextField(
                    "Filter…",
                    text: Binding(
                        get: { vm.currentTab?.filterText ?? "" },
                        set: { vm.setFilterText($0) }
                    )
                )
                .textFieldStyle(.plain)
                .font(AppFonts.ui(12))
                .foregroundStyle(p.textPrimary)
                .frame(width: 115)
                .onSubmit {
                    vm.resignTextInputFocus()
                }

                if !(vm.currentTab?.filterText.isEmpty ?? true) {
                    Button {
                        vm.setFilterText("")
                        vm.resignTextInputFocus()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(p.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help("Clear Filter")
                    .accessibilityLabel("Clear Filter")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCanvas))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).stroke(p.border, lineWidth: 1))

            // Global Everything Search & AI Action Pills (Liquid Glass)
            AdaptiveGlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        vm.openSearchOverlay()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(p.accent)
                            Text("Search")
                                .font(AppFonts.ui(12, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                            Text("⌘K")
                                .font(AppFonts.mono(10))
                                .foregroundStyle(p.textMuted)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(p.bgCard.opacity(0.7)))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .liquidGlassCapsule(interactive: true)
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("Instant Everything Search (⌘K)")
                    .accessibilityLabel("Instant Everything Search")

                    Button {
                        vm.openAIModal()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(p.accent)
                            Text("AI")
                                .font(AppFonts.ui(12, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                            Text("⌘⇧K")
                                .font(AppFonts.mono(10))
                                .foregroundStyle(p.textMuted)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(p.bgCard.opacity(0.7)))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .liquidGlassCapsule(interactive: true)
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("AI File Assistant (⌘⇧K)")
                    .accessibilityLabel("AI File Assistant")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(p.border).frame(height: 1)
        }
    }

    // MARK: - Status Bar

    private func statusBar(palette p: Palette) -> some View {
        let tab = vm.currentTab
        let totalItems = tab?.filteredEntries.count ?? 0
        let selectedCount = tab?.selectedPaths.count ?? 0
        let selectedSize = tab?.selectedTotalSize ?? 0

        return HStack(spacing: 12) {
            if tab?.isPhotosLibrary == true {
                Text("\(vm.photoTotalCount.formatted()) \(vm.photoTotalCount == 1 ? "item" : "items") · \(vm.photoFilter.label)")
                    .font(AppFonts.mono(11))
                    .foregroundStyle(p.textSecondary)
            } else {
                Text("\(totalItems.formatted()) \(totalItems == 1 ? "item" : "items")")
                    .font(AppFonts.mono(11))
                    .foregroundStyle(p.textSecondary)

                if selectedCount > 0 {
                    Text("·  \(selectedCount.formatted()) selected (\(formatSize(selectedSize)))")
                        .font(AppFonts.mono(11))
                        .foregroundStyle(p.textPrimary)
                }
            }

            if let tab, ArchiveEngine.isVirtualURL(tab.currentDir) {
                Text("·  Archive (Read-Only)")
                    .font(AppFonts.mono(10.5))
                    .foregroundStyle(p.archive)
            }

            if let tab, tab.showHidden {
                Text("·  Hidden: ON")
                    .font(AppFonts.mono(10.5))
                    .foregroundStyle(p.warning)
            }

            Spacer()

            HStack(spacing: 5) {
                Circle()
                    .fill(vm.indexMode == .indexing ? p.warning : p.success)
                    .frame(width: 6, height: 6)
                Text(vm.indexMode == .indexing ? "Indexing…" : "Indexed: \(vm.indexedCount.formatted())")
                    .font(AppFonts.mono(10.5))
                    .foregroundStyle(p.textMuted)
            }
            .help("\(vm.indexMode.label) active — press ⌘K for instant search")
            .accessibilityLabel("\(vm.indexMode.label): \(vm.indexedCount) items indexed")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .top) {
            Rectangle().fill(p.border).frame(height: 1)
        }
    }

    // MARK: - Modals

    private func ntfsReadOnlyBanner(drive: DriveInfo, palette p: Palette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 13))
                .foregroundStyle(p.warning)
            Text("NTFS Volume \"\(drive.name)\" is mounted Read-Only by macOS")
                .font(AppFonts.ui(12, weight: .medium))
                .foregroundStyle(p.textPrimary)
                .lineLimit(1)
            Spacer()
            Button {
                vm.requestEnableNTFSReadWrite(for: drive)
            } label: {
                Label(vm.ntfsBusy ? "Mounting…" : "Enable Read/Write", systemImage: "pencil.and.outline")
                    .font(AppFonts.ui(11, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(p.accent)
            .controlSize(.small)
            .disabled(vm.ntfsBusy)

            Button {
                vm.ejectDrive(drive)
            } label: {
                Image(systemName: "eject.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textSecondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .help("Safe Eject \(drive.name)")
            .accessibilityLabel("Safe Eject \(drive.name)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(p.bgCard)
        .overlay(alignment: .bottom) {
            Rectangle().fill(p.border).frame(height: 1)
        }
    }

    private func ntfsSetupModal(drive: DriveInfo, palette p: Palette) -> some View {
        let status = vm.ntfsDriverStatus
        return modalBackdrop(palette: p, onDismiss: { vm.ntfsSetupModalDrive = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.fill.badge.plus")
                        .foregroundStyle(p.accent)
                    Text("Enable NTFS Read/Write on macOS 27")
                        .font(AppFonts.ui(15, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Button { vm.ntfsSetupModalDrive = nil } label: {
                        Image(systemName: "xmark").foregroundStyle(p.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close NTFS Setup")
                }

                Divider().overlay(p.border)

                Text("macOS mounts NTFS drives (like \"\(drive.name)\") as Read-Only via FSKit. For the fastest free Read/Write on Apple Silicon without disabling SIP or kexts, install anylinuxfs (Linux kernel ntfs3):")
                    .font(AppFonts.ui(12))
                    .foregroundStyle(p.textSecondary)

                if let status {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Driver Status: \(status.summary)")
                            .font(AppFonts.mono(11, weight: .semibold))
                            .foregroundStyle(status.canRemountRW ? p.success : p.warning)
                        Text(status.installCommand)
                            .font(AppFonts.mono(10.5))
                            .foregroundStyle(p.textPrimary)
                            .textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCanvas))
                        Text("Fallback option (FUSE-T + ntfs-3g): \(status.fallbackInstallCommand)")
                            .font(AppFonts.mono(10))
                            .foregroundStyle(p.textMuted)
                            .textSelection(.enabled)
                    }
                }

                HStack {
                    Button("Copy Install Command") {
                        if let cmd = status?.installCommand {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(cmd, forType: .string)
                            vm.showToast("Copied NTFS install command")
                        }
                    }
                    Button("Open Terminal") {
                        vm.openTerminalHere()
                    }
                    Spacer()
                    Button("Re-check") {
                        vm.refreshVolumes()
                        vm.ntfsSetupModalDrive = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)
                }
            }
            .frame(width: 480)
        }
    }

    private func linuxMountModal(partition part: ExternalLinuxPartition, palette p: Palette) -> some View {
        let anylinuxfs = vm.ntfsDriverStatus?.anylinuxfsPath
        return modalBackdrop(palette: p, onDismiss: { vm.linuxMountPrompt = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.badge.plus")
                        .font(.system(size: 18))
                        .foregroundStyle(p.code)
                        .accessibilityHidden(true)
                    Text("Mount Linux Partition")
                        .font(AppFonts.ui(15, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                }
                Text("\(part.deviceNode) · \(part.sizeLabel)")
                    .font(AppFonts.mono(11.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .textSelection(.enabled)
                if let anylinuxfs {
                    Text("MacExplorer will run this command:")
                        .font(AppFonts.ui(12))
                        .foregroundStyle(p.textSecondary)
                    Text(NTFSManager.linuxMountCommand(anylinuxfsPath: anylinuxfs, deviceNode: part.deviceNode, readOnly: true))
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCanvas))
                    Text("macOS will then ask for your administrator password, because reading a whole disk partition needs it. Read-Only cannot change anything on the Linux disk; Read-Write (without -o ro) lets you copy files onto it.")
                        .font(AppFonts.ui(11.5))
                        .foregroundStyle(p.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Cancel") { vm.linuxMountPrompt = nil }
                            .accessibilityLabel("Cancel mounting \(part.deviceNode)")
                        Spacer()
                        Button("Mount Read-Write") { vm.mountLinuxPartition(part, readOnly: false) }
                            .disabled(vm.ntfsBusy)
                            .accessibilityLabel("Mount \(part.deviceNode) read-write")
                        Button("Mount Read-Only") { vm.mountLinuxPartition(part, readOnly: true) }
                            .buttonStyle(.borderedProminent)
                            .tint(p.accent)
                            .keyboardShortcut(.defaultAction)
                            .disabled(vm.ntfsBusy)
                            .accessibilityLabel("Mount \(part.deviceNode) read-only")
                    }
                } else {
                    Text("Reading Linux disks (ext4, Btrfs, XFS) needs the free tool anylinuxfs. Install it in Terminal, then press Re-check:")
                        .font(AppFonts.ui(12))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(vm.ntfsDriverStatus?.installCommand ?? "brew tap nohajc/anylinuxfs && brew install anylinuxfs")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCanvas))
                    HStack {
                        Button("Cancel") { vm.linuxMountPrompt = nil }
                            .accessibilityLabel("Close Linux mount help")
                        Spacer()
                        Button("Open Terminal") { vm.openTerminalHere() }
                            .accessibilityLabel("Open Terminal to install anylinuxfs")
                        Button("Re-check") {
                            vm.refreshVolumes()
                            vm.linuxMountPrompt = nil
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)
                        .accessibilityLabel("Re-check for anylinuxfs")
                    }
                }
            }
            .frame(width: 480)
        }
    }

    private func newFolderModal(palette p: Palette) -> some View {
        modalBackdrop(palette: p, onDismiss: { vm.newFolderModalOpen = false }) {
            VStack(alignment: .leading, spacing: 12) {
                Text("New Folder")
                    .font(AppFonts.ui(15, weight: .bold))
                    .foregroundStyle(p.textPrimary)
                TextField("Folder name", text: $vm.newFolderDraft)
                    .textFieldStyle(.roundedBorder)
                    .focused($newFolderFieldFocused)
                    .onAppear {
                        DispatchQueue.main.async { newFolderFieldFocused = true }
                    }
                    .onSubmit { vm.commitNewFolder() }
                    .onExitCommand { vm.newFolderModalOpen = false }
                HStack {
                    Spacer()
                    Button("Cancel") { vm.newFolderModalOpen = false }
                    Button("Create") { vm.commitNewFolder() }
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)
                }
            }
            .frame(width: 340)
        }
    }

    private func confirmDeleteModal(paths: [URL], palette p: Palette) -> some View {
        modalBackdrop(palette: p, onDismiss: { vm.confirmPermDeletePaths = nil }) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(p.danger)
                    Text("Permanently Delete \(paths.count) Item(s)?")
                        .font(AppFonts.ui(14.5, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                }
                Text("This action bypasses the Trash and cannot be undone.")
                    .font(AppFonts.ui(12.5))
                    .foregroundStyle(p.textSecondary)
                HStack {
                    Spacer()
                    Button("Cancel") { vm.confirmPermDeletePaths = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Delete Permanently", role: .destructive) { vm.confirmPermanentDelete() }
                        .buttonStyle(.borderedProminent)
                        .tint(p.danger)
                }
            }
            .frame(width: 380)
        }
    }

    private func propertiesModalView(props: FileProperties, palette p: Palette) -> some View {
        modalBackdrop(palette: p, onDismiss: { vm.propertiesModal = nil }) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Properties")
                        .font(AppFonts.ui(15, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Button { vm.propertiesModal = nil } label: {
                        Image(systemName: "xmark").foregroundStyle(p.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help("Close Properties (Esc)")
                    .accessibilityLabel("Close Properties")
                }
                Divider().overlay(p.border)
                propRow("Name", props.name, palette: p)
                propRow("Kind", props.kindLabel, palette: p)
                propRow("Path", props.path.path, palette: p)
                if let count = props.itemCount {
                    propRow("Items", "\(count) items", palette: p)
                } else {
                    propRow("Size", "\(formatSize(props.sizeBytes)) (\(props.sizeBytes.formatted()) bytes)", palette: p)
                }
                propRow("Modified", formatDate(props.modified), palette: p)
                propRow("Created", formatDate(props.created), palette: p)
                propRow("Permissions", "0\(props.permissionsOctal)", palette: p)
                if !props.isDir {
                    HStack(alignment: .top, spacing: 10) {
                        Text("SHA-256")
                            .font(AppFonts.ui(12, weight: .semibold))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                            .frame(width: 128, alignment: .trailing)
                        if let hash = vm.propertiesSHA256 {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(hash)
                                    .font(AppFonts.mono(10.5))
                                    .foregroundStyle(p.textPrimary)
                                    .textSelection(.enabled)
                                Button("Copy SHA-256") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(hash, forType: .string)
                                    vm.showToast("Copied SHA-256 checksum")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        } else if vm.propertiesSHA256Loading {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("Computing…")
                                    .font(AppFonts.ui(11.5))
                                    .foregroundStyle(p.textMuted)
                            }
                        } else {
                            Button("Compute SHA-256") {
                                vm.computePropertiesSHA256(for: props.path)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer()
                    }
                }
                HStack {
                    Spacer()
                    Button("Copy Path") { vm.copyPath(props.path) }
                    Button("Done") { vm.propertiesModal = nil }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)
                }
                .padding(.top, 4)
            }
            .frame(minWidth: 460, maxWidth: 520)
        }
    }

    private func propRow(_ label: String, _ value: String, palette p: Palette) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(AppFonts.ui(12, weight: .semibold))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
                .frame(width: 128, alignment: .trailing)
            Text(value)
                .font(AppFonts.mono(11.5))
                .foregroundStyle(p.textPrimary)
                .textSelection(.enabled)
            Spacer()
        }
    }

    private func modalBackdrop<Content: View>(
        palette p: Palette,
        onDismiss: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
            content()
                .padding(18)
                .liquidGlassRounded(16, interactive: false)
                .shadow(color: .black.opacity(0.28), radius: 24, y: 12)
        }
    }

    private func navButton(_ symbol: String, enabled: Bool, palette p: Palette, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? p.textPrimary : p.textMuted.opacity(0.4))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(help)
    }

    private func paneResizeHandle(
        box: PreviewResizeBox,
        palette p: Palette,
        currentWidth: CGFloat,
        label: String,
        help: String,
        onChange: @escaping (CGFloat, CGFloat) -> Void,
        onEnd: @escaping () -> Void,
        onReset: @escaping () -> Void
    ) -> some View {
        ZStack {
            Rectangle()
                .fill(box.isDragging ? p.accent : p.border)
                .frame(width: box.isDragging ? 2 : 1)

            Capsule()
                .fill(
                    box.isDragging
                        ? p.accent
                        : p.textMuted.opacity(box.isHovering ? 0.85 : 0.32)
                )
                .frame(width: 3, height: 28)
        }
        .frame(width: 10)
        .frame(maxHeight: .infinity)
        .background(p.bgCanvas.opacity(0.001))
        .contentShape(Rectangle())
        .onHover { hovering in
            box.setHovering(hovering)
        }
        .onDisappear {
            box.resetCursor()
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if box.dragStartWidth == nil {
                        box.dragStartWidth = currentWidth
                        box.isDragging = true
                        NSCursor.resizeLeftRight.set()
                    }
                    let start = box.dragStartWidth ?? currentWidth
                    onChange(start, value.translation.width)
                }
                .onEnded { _ in
                    box.dragStartWidth = nil
                    box.isDragging = false
                    onEnd()
                    if !box.isHovering {
                        NSCursor.arrow.set()
                    }
                }
        )
        .onTapGesture(count: 2) {
            onReset()
        }
        .help(help)
        .accessibilityLabel(label)
    }

    private func iconToggleButton(symbol: String, active: Bool, palette p: Palette, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? p.accent : p.textSecondary)
                .frame(width: 28, height: 24)
                .liquidGlassCapsule(interactive: true, tint: active ? p.accent.opacity(0.22) : nil)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

@MainActor
private final class PreviewResizeBox: ObservableObject {
    @Published var isHovering: Bool = false
    @Published var isDragging: Bool = false
    var dragStartWidth: CGFloat?

    func setHovering(_ hovering: Bool) {
        isHovering = hovering
        if hovering || isDragging {
            NSCursor.resizeLeftRight.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    func resetCursor() {
        isHovering = false
        isDragging = false
        dragStartWidth = nil
        NSCursor.arrow.set()
    }
}

/// Shared right-click context menu items for toggling top & bottom chrome bars and panes.
public struct BarsVisibilityMenuItems: View {
    @ObservedObject var vm: ExplorerViewModel

    public var body: some View {
        Button {
            vm.toggleTabBar()
        } label: {
            Label("Tab Bar", systemImage: vm.showTabBar ? "checkmark" : "")
        }
        Button {
            vm.togglePathBar()
        } label: {
            Label("Path & Navigation Bar", systemImage: vm.showPathBar ? "checkmark" : "")
        }
        Button {
            vm.toggleStatusBar()
        } label: {
            Label("Status Bar", systemImage: vm.showStatusBar ? "checkmark" : "")
        }
        Divider()
        Button {
            vm.toggleSidebar()
        } label: {
            Label("Sidebar", systemImage: vm.showSidebar ? "checkmark" : "")
        }
        Button {
            vm.togglePreviewPane()
        } label: {
            Label("Preview Pane", systemImage: vm.showPreviewPane ? "checkmark" : "")
        }
        if vm.hasHiddenBars {
            Divider()
            Button {
                vm.showAllBars()
            } label: {
                Label("Show All Bars", systemImage: "rectangle.3.group")
            }
        }
    }
}
