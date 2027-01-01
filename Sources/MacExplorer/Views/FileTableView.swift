import SwiftUI
import AppKit

private struct MarqueeItemFrameKey: PreferenceKey {
    static let defaultValue: [URL: CGRect] = [:]
    static func reduce(value: inout [URL: CGRect], nextValue: () -> [URL: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

@MainActor
private final class MarqueeSelectionBox: ObservableObject {
    @Published var rect: CGRect? = nil
    var startPoint: CGPoint? = nil
    var baselineSelection: Set<URL> = []
    var itemFrames: [URL: CGRect] = [:]

    func update(start: CGPoint, current: CGPoint, currentSelected: Set<URL>, additive: Bool) -> Set<URL> {
        if startPoint == nil {
            startPoint = start
            baselineSelection = additive ? currentSelected : []
        }
        let origin = startPoint ?? start
        let box = CGRect(
            x: min(origin.x, current.x),
            y: min(origin.y, current.y),
            width: abs(current.x - origin.x),
            height: abs(current.y - origin.y)
        )
        rect = box
        var hits = Set<URL>()
        for (url, frame) in itemFrames where frame.intersects(box) {
            hits.insert(url)
        }
        return hits
    }

    func finish() {
        rect = nil
        startPoint = nil
        baselineSelection = []
    }
}

public struct FileTableView: View {
    @ObservedObject var vm: ExplorerViewModel
    @StateObject private var marquee = MarqueeSelectionBox()

    public var body: some View {
        let p = vm.palette
        guard let tab = vm.currentTab else {
            return AnyView(EmptyView())
        }

        if tab.loading && tab.filteredEntries.isEmpty {
            return AnyView(
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading directory…")
                        .font(AppFonts.ui(13))
                        .foregroundStyle(p.textMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
            )
        }

        if let err = tab.error {
            let isOnLocalVolume = vm.drives.contains { drv in
                !drv.isNetwork && drv.root.path != "/" && NetworkLocationMatcher.isPath(tab.currentDir, insideVolume: drv.root)
            }
            let isRemoteError = !isOnLocalVolume && (
                tab.currentDir.path.hasPrefix("/Volumes/")
                || err.localizedCaseInsensitiveContains("did not respond in time")
                || err.localizedCaseInsensitiveContains("timed out")
                || err.localizedCaseInsensitiveContains("disconnect")
            )
            let matchedNAS = isRemoteError ? vm.matchedNASLocation(for: tab.currentDir) : nil
            return AnyView(
                VStack(spacing: 10) {
                    Image(systemName: isRemoteError ? "externaldrive.badge.exclamationmark" : "exclamationmark.triangle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(p.warning)
                        .accessibilityHidden(true)
                    Text(err)
                        .font(AppFonts.ui(13))
                        .foregroundStyle(p.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    HStack(spacing: 10) {
                        Button("Retry") { vm.reload() }
                        if let matchedNAS {
                            Button("Reconnect") {
                                vm.connectOrOpenSavedNAS(matchedNAS)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(p.accent)
                        }
                        Button("Go Up") { vm.goUp() }
                        if isRemoteError {
                            Button("Go Home") { vm.goHome() }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
            )
        }

        if tab.filteredEntries.isEmpty && tab.viewMode != .columns {
            return AnyView(
                VStack(spacing: 8) {
                    Image(systemName: tab.filterText.isEmpty ? "folder" : "magnifyingglass")
                        .font(.system(size: 28))
                        .foregroundStyle(p.textMuted)
                    Text(tab.filterText.isEmpty ? "This folder is empty" : "No items match \"\(tab.filterText)\"")
                        .font(AppFonts.ui(13.5, weight: .medium))
                        .foregroundStyle(p.textSecondary)
                    if !tab.filterText.isEmpty {
                        Button("Clear Filter") { vm.setFilterText("") }
                            .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
            )
        }

        let contentView: AnyView
        switch tab.viewMode {
        case .details:
            contentView = AnyView(detailsList(tab: tab, palette: p))
        case .grid:
            contentView = AnyView(gridView(tab: tab, palette: p))
        case .columns:
            contentView = AnyView(ColumnsView(vm: vm))
        }

        if let (archiveURL, _) = ArchiveEngine.parseVirtualURL(tab.currentDir) {
            return AnyView(
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "archivebox.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.archive)
                        Text("Browsing Archive (Read-Only) — \(archiveURL.lastPathComponent)")
                            .font(AppFonts.ui(11.5, weight: .medium))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button {
                            vm.extractArchiveHere(archiveURL)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "tray.and.arrow.down")
                                    .font(.system(size: 10.5))
                                Text("Extract Here")
                                    .font(AppFonts.ui(11, weight: .semibold))
                            }
                            .foregroundStyle(p.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgSelected))
                        }
                        .buttonStyle(.plain)
                        .help("Extract entire archive into sibling folder")
                        .accessibilityLabel("Extract entire archive here")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(p.bgToolbar)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(p.border).frame(height: 1)
                    }

                    contentView
                }
            )
        }
        return contentView
    }

    private func detailsList(tab: TabState, palette p: Palette) -> some View {
        let columns = vm.detailsColumns.order
        return GeometryReader { geo in
            let nonNameSum: CGFloat = columns.reduce(0) { acc, col in
                acc + (col == .name ? 0 : vm.detailsColumns.width(for: col))
            }
            // Exact horizontal chrome: 12pt left + 12pt right padding (24pt) + 10pt resize handle per column
            let chromeOverhead: CGFloat = CGFloat(columns.count) * 10 + 24
            let baseNameW = vm.detailsColumns.width(for: .name)
            // Always let Name absorb leftover panel width so the rightmost column snaps flush to the Preview Pane
            let nameW = max(baseNameW, geo.size.width - nonNameSum - chromeOverhead)
            let isNameAutoFilled = nameW > baseNameW + 0.5

            let resolvedWidth: (DetailsColumnID) -> CGFloat = { col in
                col == .name ? nameW : vm.detailsColumns.width(for: col)
            }
            let totalRowWidth = max(
                geo.size.width,
                columns.reduce(0) { $0 + resolvedWidth($1) + 10 } + 24
            )

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(spacing: 0) {
                    // Sortable, Reorderable, Resizable column header bar
                    HStack(spacing: 0) {
                        ForEach(Array(columns.enumerated()), id: \.element) { idx, col in
                            let colW = resolvedWidth(col)
                            HStack(spacing: 0) {
                                detailsColumnHeaderButton(col: col, index: idx, total: columns.count, tab: tab, palette: p)
                                    .frame(width: colW, alignment: col.isTrailingAligned ? .trailing : .leading)
                                    .draggable("col:\(col.rawValue)")
                                    .dropDestination(for: String.self) { items, _ in
                                        guard let payload = items.first,
                                              payload.hasPrefix("col:"),
                                              let src = DetailsColumnID(rawValue: String(payload.dropFirst(4))) else {
                                            return false
                                        }
                                        vm.moveDetailsColumn(from: src, to: col)
                                        return true
                                    }
                                    .contextMenu {
                                        detailsColumnContextMenu(col: col, index: idx, total: columns.count)
                                    }

                                let nextColW: CGFloat? = (idx + 1 < columns.count) ? resolvedWidth(columns[idx + 1]) : nil
                                ColumnResizeHandle(
                                    column: col,
                                    currentWidth: colW,
                                    adjacentWidth: nextColW,
                                    palette: p,
                                    onResize: { startW, adjStartW, delta in
                                        vm.resizeDetailsColumnLive(
                                            at: idx,
                                            startWidth: startW,
                                            adjacentStartWidth: adjStartW,
                                            delta: delta,
                                            isNameAutoFilled: col == .name && isNameAutoFilled
                                        )
                                    },
                                    onResizeEnded: {
                                        vm.persistDetailsColumns()
                                    },
                                    onReset: {
                                        vm.resetDetailsColumnWidth(col)
                                    }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .frame(width: totalRowWidth, alignment: .leading)
                    .background(p.bgToolbar)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(p.border).frame(height: 1)
                    }

                    // Virtualized rows
                    GeometryReader { vGeo in
                        ScrollViewReader { proxy in
                            ScrollView(.vertical) {
                                ZStack(alignment: .topLeading) {
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            vm.clearSelection()
                                        }

                                    LazyVStack(spacing: 1) {
                                        let _ = vm.tagVersion
                                        ForEach(Array(tab.filteredEntries.enumerated()), id: \.element.id) { index, entry in
                                            FileRowView(
                                                vm: vm,
                                                entry: entry,
                                                index: index,
                                                columns: columns,
                                                nameWidth: nameW,
                                                isSelected: tab.selectedPaths.contains(entry.path),
                                                isFocused: tab.focusedIndex == index,
                                                tag: vm.tag(for: entry.path),
                                                palette: p
                                            )
                                            .id(entry.id)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    .padding(.horizontal, 6)

                                    if let rect = marquee.rect {
                                        Rectangle()
                                            .fill(p.accent.opacity(0.14))
                                            .overlay(Rectangle().stroke(p.accent.opacity(0.8), lineWidth: 1))
                                            .frame(width: rect.width, height: rect.height)
                                            .offset(x: rect.minX, y: rect.minY)
                                            .allowsHitTesting(false)
                                    }
                                }
                                .frame(width: totalRowWidth, alignment: .topLeading)
                                .frame(minHeight: vGeo.size.height, alignment: .topLeading)
                                .coordinateSpace(name: "marqueeSpace")
                                .onPreferenceChange(MarqueeItemFrameKey.self) { frames in
                                    marquee.itemFrames = frames
                                }
                                .gesture(
                                    DragGesture(minimumDistance: 4, coordinateSpace: .named("marqueeSpace"))
                                        .onChanged { val in
                                            let mods = NSEvent.modifierFlags
                                            let additive = mods.contains(.command) || mods.contains(.shift)
                                            let hits = marquee.update(
                                                start: val.startLocation,
                                                current: val.location,
                                                currentSelected: tab.selectedPaths,
                                                additive: additive
                                            )
                                            vm.applyMarqueeSelection(hits, baseline: marquee.baselineSelection, additive: additive)
                                        }
                                        .onEnded { _ in
                                            marquee.finish()
                                            vm.syncPreviewWithFocus()
                                        }
                                )
                            }
                            .background(p.bgCanvas)
                            .contextMenu {
                                EmptyCanvasContextMenu(vm: vm)
                            }
                            .dropDestination(for: URL.self) { urls, _ in
                                vm.dropMove(urls: urls, into: tab.currentDir)
                                return true
                            }
                            .onChange(of: tab.focusedIndex) { _, newFocus in
                                if let idx = newFocus, idx >= 0, idx < tab.filteredEntries.count {
                                    proxy.scrollTo(tab.filteredEntries[idx].id, anchor: nil)
                                }
                            }
                        }
                    }
                }
                .frame(width: totalRowWidth, alignment: .leading)
            }
            .overlay(alignment: .topTrailing) {
                // Pinned 1-click Column Picker menu (never scrolls off-screen when many columns are enabled)
                Menu {
                    ForEach(DetailsColumnID.allCases.filter { $0 != .name }) { col in
                        let visible = vm.detailsColumns.order.contains(col)
                        Button {
                            vm.toggleDetailsColumn(col)
                        } label: {
                            Label(col.title, systemImage: visible ? "checkmark" : "")
                        }
                    }
                    Divider()
                    Button("Reset Columns to Default") {
                        vm.resetDetailsColumns()
                    }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(p.textMuted)
                        .frame(width: 28, height: 26 + max(0, AppFonts.fontSizeOffset) * 1.4)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(p.border.opacity(0.85)).frame(width: 1)
                        }
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(p.border).frame(height: 1)
                        }
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28, height: 26 + max(0, AppFonts.fontSizeOffset) * 1.4)
                .help("Customize Columns (Add / Hide / Reset)")
                .accessibilityLabel("Customize Columns")
            }
        }
    }

    private func detailsColumnHeaderButton(
        col: DetailsColumnID,
        index: Int,
        total: Int,
        tab: TabState,
        palette p: Palette
    ) -> some View {
        let isSorted = (col.sortKey != nil && tab.sortKey == col.sortKey)
        return Button {
            if let key = col.sortKey {
                vm.setSort(key)
            }
        } label: {
            HStack(spacing: 4) {
                if col.isTrailingAligned {
                    Spacer(minLength: 0)
                }
                Text(col.title)
                    .font(AppFonts.ui(11.5, weight: .semibold))
                    .foregroundStyle(isSorted ? p.accent : p.textSecondary)
                    .lineLimit(1)
                if isSorted {
                    Image(systemName: tab.sortOrder == .asc ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(p.accent)
                }
                if !col.isTrailingAligned {
                    Spacer(minLength: 0)
                }
            }
            .padding(.leading, col.isTrailingAligned ? 0 : 6)
            .padding(.trailing, col.isTrailingAligned ? 6 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(col.title) — Click to sort, drag header to reorder, right-click to add/hide columns")
        .accessibilityLabel("\(col.title) column header")
    }

    @ViewBuilder
    private func detailsColumnContextMenu(col: DetailsColumnID, index: Int, total: Int) -> some View {
        if index > 0 {
            Button("Move '\(col.title)' Left") {
                vm.moveDetailsColumnByOffset(col, delta: -1)
            }
        }
        if index < total - 1 {
            Button("Move '\(col.title)' Right") {
                vm.moveDetailsColumnByOffset(col, delta: 1)
            }
        }
        if col != .name {
            Button("Hide '\(col.title)' Column") {
                vm.toggleDetailsColumn(col)
            }
        }
        Divider()
        ForEach(DetailsColumnID.allCases.filter { $0 != .name }) { option in
            let visible = vm.detailsColumns.order.contains(option)
            Button {
                vm.toggleDetailsColumn(option)
            } label: {
                Label(option.title, systemImage: visible ? "checkmark" : "")
            }
        }
        Divider()
        Button("Reset Columns to Default") {
            vm.resetDetailsColumns()
        }
    }

    private func gridView(tab: TabState, palette p: Palette) -> some View {
        VStack(spacing: 0) {
            // Grid Control Bar (matches Details column header height for seamless ⌘1 ↔ ⌘2 transitions)
            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    sortHeader("Name", key: .name, tab: tab, palette: p)
                    sortHeader("Modified", key: .modified, tab: tab, palette: p)
                    sortHeader("Size", key: .size, tab: tab, palette: p)
                    sortHeader("Kind", key: .kind, tab: tab, palette: p)
                }

                Spacer(minLength: 8)

                ThumbnailSizeControlView(vm: vm, palette: p)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(minHeight: 29)
            .background(p.bgToolbar)
            .overlay(alignment: .bottom) {
                Rectangle().fill(p.border).frame(height: 1)
            }

            GeometryReader { geo in
                let cardMinWidth = min(vm.thumbnailSize, max(84, geo.size.width - 24))
                let colCount = ExplorerViewModel.gridColumnCount(
                    forWidth: geo.size.width,
                    minCardWidth: cardMinWidth,
                    spacing: 12,
                    horizontalPadding: 24
                )
                let cols = Array(repeating: GridItem(.flexible(minimum: cardMinWidth), spacing: 12), count: colCount)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        ZStack(alignment: .topLeading) {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    vm.clearSelection()
                                }

                            LazyVGrid(columns: cols, spacing: 12) {
                                let _ = vm.tagVersion
                                ForEach(Array(tab.filteredEntries.enumerated()), id: \.element.id) { index, entry in
                                    GridItemCardView(
                                        vm: vm,
                                        entry: entry,
                                        index: index,
                                        cardWidth: cardMinWidth,
                                        isSelected: tab.selectedPaths.contains(entry.path),
                                        tag: vm.tag(for: entry.path),
                                        palette: p
                                    )
                                    .id(entry.id)
                                }
                            }
                            .padding(12)

                            if let rect = marquee.rect {
                                Rectangle()
                                    .fill(p.accent.opacity(0.14))
                                    .overlay(Rectangle().stroke(p.accent.opacity(0.8), lineWidth: 1))
                                    .frame(width: rect.width, height: rect.height)
                                    .offset(x: rect.minX, y: rect.minY)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                        .coordinateSpace(name: "marqueeSpace")
                        .onPreferenceChange(MarqueeItemFrameKey.self) { frames in
                            marquee.itemFrames = frames
                        }
                        .gesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .named("marqueeSpace"))
                                .onChanged { val in
                                    let mods = NSEvent.modifierFlags
                                    let additive = mods.contains(.command) || mods.contains(.shift)
                                    let hits = marquee.update(
                                        start: val.startLocation,
                                        current: val.location,
                                        currentSelected: tab.selectedPaths,
                                        additive: additive
                                    )
                                    vm.applyMarqueeSelection(hits, baseline: marquee.baselineSelection, additive: additive)
                                }
                                .onEnded { _ in
                                    marquee.finish()
                                    vm.syncPreviewWithFocus()
                                }
                        )
                    }
                    .background(p.bgCanvas)
                    .contextMenu {
                        EmptyCanvasContextMenu(vm: vm)
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        vm.dropMove(urls: urls, into: tab.currentDir)
                        return true
                    }
                    .onAppear {
                        vm.gridColumnCount = colCount
                    }
                    .onChange(of: colCount) { _, newCount in
                        vm.gridColumnCount = newCount
                    }
                    .onChange(of: tab.focusedIndex) { _, newFocus in
                        if let idx = newFocus, idx >= 0, idx < tab.filteredEntries.count {
                            proxy.scrollTo(tab.filteredEntries[idx].id, anchor: nil)
                        }
                    }
                }
            }
        }
    }

    private func sortHeader(_ title: String, key: SortKey, tab: TabState, palette p: Palette) -> some View {
        Button {
            vm.setSort(key)
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(AppFonts.ui(11.5, weight: .semibold))
                    .foregroundStyle(tab.sortKey == key ? p.accent : p.textSecondary)
                if tab.sortKey == key {
                    Image(systemName: tab.sortOrder == .asc ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(p.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(title)")
        .accessibilityLabel("Sort by \(title)")
    }
}

private final class RowHoverBox: ObservableObject {
    @Published var isHovered = false
}

@MainActor
private final class ColumnResizeBox: ObservableObject {
    @Published var isHovering = false
    @Published var isDragging = false
    var dragStartWidth: CGFloat?
    var dragStartAdjacentWidth: CGFloat?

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
        dragStartAdjacentWidth = nil
        NSCursor.arrow.set()
    }
}

private struct ColumnResizeHandle: View {
    let column: DetailsColumnID
    let currentWidth: CGFloat
    let adjacentWidth: CGFloat?
    let palette: Palette
    let onResize: (CGFloat, CGFloat?, CGFloat) -> Void
    let onResizeEnded: () -> Void
    let onReset: () -> Void

    @StateObject private var box = ColumnResizeBox()

    var body: some View {
        ZStack {
            Rectangle()
                .fill(box.isDragging ? palette.accent : (box.isHovering ? palette.textMuted.opacity(0.75) : palette.border.opacity(0.65)))
                .frame(width: box.isDragging ? 2 : (box.isHovering ? 1.5 : 1), height: 15)
        }
        .frame(width: 10, height: 22)
        .contentShape(Rectangle())
        .onHover { box.setHovering($0) }
        .onDisappear { box.resetCursor() }
        .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if box.dragStartWidth == nil {
                        box.dragStartWidth = currentWidth
                        box.dragStartAdjacentWidth = adjacentWidth
                        box.isDragging = true
                        NSCursor.resizeLeftRight.set()
                    }
                    let start = box.dragStartWidth ?? currentWidth
                    onResize(start, box.dragStartAdjacentWidth, value.translation.width)
                }
                .onEnded { _ in
                    box.dragStartWidth = nil
                    box.dragStartAdjacentWidth = nil
                    box.isDragging = false
                    onResizeEnded()
                    if !box.isHovering {
                        NSCursor.arrow.set()
                    }
                }
        )
        .onTapGesture(count: 2) {
            onReset()
        }
        .help("Drag to resize '\(column.title)' column (Double-click to reset)")
        .accessibilityLabel("Resize \(column.title) column")
    }
}

private struct FileRowView: View {
    @ObservedObject var vm: ExplorerViewModel
    let entry: FileEntry
    let index: Int
    let columns: [DetailsColumnID]
    let nameWidth: CGFloat
    let isSelected: Bool
    let isFocused: Bool
    let tag: FinderTag?
    let palette: Palette

    @StateObject private var hover = RowHoverBox()
    @FocusState private var renameFocused: Bool

    var body: some View {
        let isHovered = hover.isHovered
        let isRenaming = vm.renameState?.target == entry.path
        let dimmedByFolderDiff = vm.showSplitPane && vm.showDualPaneDiff && !entry.isDir
            && vm.dualPaneDiffSummary?.leftStatuses[entry.path] == .identical
        HStack(spacing: 0) {
            ForEach(columns) { col in
                let colW = (col == .name) ? nameWidth : vm.detailsColumns.width(for: col)
                cellView(for: col, isRenaming: isRenaming)
                    .padding(.leading, col.isTrailingAligned ? 0 : 6)
                    .padding(.trailing, col.isTrailingAligned ? 6 : 0)
                    .frame(width: colW, alignment: col.isTrailingAligned ? .trailing : .leading)
                    .padding(.trailing, 10)
            }
        }
        .opacity(dimmedByFolderDiff ? 0.5 : 1.0)
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? palette.bgSelected : (isHovered ? palette.bgHover.opacity(0.6) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(isFocused && isSelected ? palette.accent.opacity(0.8) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .accessibilityLabel(entry.name)
        .onHover { hovering in
            hover.isHovered = hovering
        }
        .onTapGesture(count: 2) {
            guard !isRenaming else { return }
            vm.activateEntry(entry)
        }
        .onTapGesture(count: 1) {
            guard !isRenaming else { return }
            let mods = NSEvent.modifierFlags
            vm.selectRow(index, command: mods.contains(.command), shift: mods.contains(.shift))
        }
        .contextMenu {
            FileContextMenu(vm: vm, entry: entry)
        }
        .background(
            GeometryReader { g in
                Color.clear.preference(
                    key: MarqueeItemFrameKey.self,
                    value: [entry.path: g.frame(in: .named("marqueeSpace"))]
                )
            }
        )
        .draggable(entry.path)
        .dropDestination(for: URL.self) { urls, _ in
            guard entry.isDir else { return false }
            vm.dropMove(urls: urls, into: entry.path)
            return true
        }
    }

    @ViewBuilder
    private func cellView(for col: DetailsColumnID, isRenaming: Bool) -> some View {
        switch col {
        case .name:
            HStack(spacing: 8) {
                EntryIconView(entry: entry, iconSize: 17, symbolSize: 13.5, frameWidth: 18, palette: palette)

                if isRenaming {
                    TextField("", text: Binding(
                        get: { vm.renameState?.draft ?? entry.name },
                        set: { vm.renameState?.draft = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(AppFonts.ui(12.5))
                    .focused($renameFocused)
                    .onAppear { renameFocused = true }
                    .onSubmit { vm.commitRename() }
                    .onExitCommand { vm.cancelRename() }
                } else {
                    HStack(spacing: 6) {
                        Text(entry.name)
                            .font(AppFonts.ui(12.5, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(entry.isHidden ? palette.textMuted : palette.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if entry.isCloudOnly {
                            Button {
                                vm.downloadCloudItem(at: entry.path, displayName: entry.name)
                            } label: {
                                Image(systemName: "icloud.and.arrow.down")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                            .help("Stored in iCloud — click to download")
                            .accessibilityLabel("Download \(entry.name) from iCloud")
                        }
                        if let tag, !columns.contains(.tags) {
                            Circle()
                                .fill(tag.color)
                                .frame(width: 7, height: 7)
                        }
                        if vm.showSplitPane, vm.showDualPaneDiff,
                           let status = vm.dualPaneDiffSummary?.leftStatuses[entry.path],
                           status != .identical {
                            DualPaneDiffBadge(status: status, isLeftPane: true, palette: palette)
                        }
                    }
                }
            }

        case .modified:
            Text(formatDate(entry.modified))
                .font(AppFonts.mono(11))
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)

        case .created:
            Text(formatDate(entry.created))
                .font(AppFonts.mono(11))
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)

        case .kind:
            Text(entry.isDir ? "Folder" : (entry.extensionLower.isEmpty ? entry.kind.label : entry.extensionLower.uppercased()))
                .font(AppFonts.ui(11.5))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)

        case .fileExtension:
            Text(entry.isDir || entry.extensionLower.isEmpty ? "—" : ".\(entry.extensionLower)")
                .font(AppFonts.mono(11))
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)

        case .size:
            Text(entry.isDir ? "—" : formatSize(entry.size))
                .font(AppFonts.mono(11.5))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)

        case .tags:
            if let tag {
                HStack(spacing: 5) {
                    Circle()
                        .fill(tag.color)
                        .frame(width: 7, height: 7)
                    Text(tag.label)
                        .font(AppFonts.ui(11))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
            } else {
                Text("—")
                    .font(AppFonts.mono(11))
                    .foregroundStyle(palette.textMuted.opacity(0.6))
            }

        case .folder:
            Text(entry.path.deletingLastPathComponent().lastPathComponent)
                .font(AppFonts.ui(11.5))
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

public struct FileContextMenu: View {
    @ObservedObject var vm: ExplorerViewModel
    let entry: FileEntry

    public var body: some View {
        let targets: [URL] = {
            if let tab = vm.currentTab, tab.selectedPaths.contains(entry.path), tab.selectedPaths.count > 1 {
                return Array(tab.selectedPaths)
            }
            return [entry.path]
        }()
        let isMulti = targets.count > 1
        let openWithApps: [URL] = entry.isDir
            ? []
            : Array(NSWorkspace.shared.urlsForApplications(toOpen: entry.path).prefix(10))
        let currentTag = vm.tag(for: entry.path)

        // 1. Open & Open With (macOS Finder + Windows Explorer)
        Button {
            vm.activateEntry(entry)
        } label: {
            Label("Open", systemImage: entry.isDir ? "folder" : "arrow.up.forward.app")
        }
        if !entry.isDir && !openWithApps.isEmpty {
            Menu {
                ForEach(openWithApps, id: \.self) { appURL in
                    Button {
                        vm.openFile(entry.path, withApplication: appURL)
                    } label: {
                        Label {
                            Text(appURL.deletingPathExtension().lastPathComponent)
                        } icon: {
                            Image(nsImage: appMenuIcon(for: appURL))
                        }
                    }
                }
            } label: {
                Label("Open With", systemImage: "square.and.arrow.up.on.square")
            }
        }
        if entry.isDir {
            Button { vm.openNewTab(dir: entry.path) } label: {
                Label("Open in New Tab", systemImage: "plus.rectangle.on.folder")
            }
            Button { vm.togglePin(entry.path) } label: {
                Label(
                    vm.isPinned(entry.path) ? "Unpin from Quick Access" : "Pin to Quick Access",
                    systemImage: vm.isPinned(entry.path) ? "pin.slash" : "pin"
                )
            }
            Button { vm.openTerminalHere(dir: entry.path) } label: {
                Label("Open in Terminal", systemImage: "terminal")
            }
        }
        if !isMulti && entry.isCloudOnly {
            Button { vm.downloadCloudItem(at: entry.path, displayName: entry.name) } label: {
                Label("Download from iCloud", systemImage: "icloud.and.arrow.down")
            }
            Divider()
        }
        Button {
            vm.requestPreview(for: entry.path)
            vm.quickLookOpen = true
        } label: {
            Label("Quick Look", systemImage: "eye")
        }
        Button {
            NativeQuickLookController.shared.toggle(for: targets)
        } label: {
            Label("Native macOS Quick Look", systemImage: "macwindow")
        }

        Divider()

        // 2. Core Clipboard & Edit (Windows Explorer + Finder)
        Button { vm.cutSelection(paths: targets) } label: {
            Label(isMulti ? "Cut \(targets.count) Items" : "Cut", systemImage: "scissors")
        }
        Button { vm.copySelection(paths: targets) } label: {
            Label(isMulti ? "Copy \(targets.count) Items" : "Copy", systemImage: "doc.on.doc")
        }
        if !isMulti && entry.kind == .image {
            Button { vm.copyImageFileToClipboard(entry.path) } label: {
                Label("Copy Image", systemImage: "photo")
            }
            Button { vm.copyOCRTextFromImage(url: entry.path) } label: {
                Label("Copy Text (OCR)", systemImage: "text.viewfinder")
            }
            Menu {
                Button { vm.convertImageFile(entry.path, format: .png, stripMetadata: false) } label: {
                    Label("Convert to PNG", systemImage: "photo")
                }
                Button { vm.convertImageFile(entry.path, format: .jpeg, stripMetadata: false) } label: {
                    Label("Convert to JPEG", systemImage: "photo")
                }
                Button { vm.convertImageFile(entry.path, format: .heic, stripMetadata: false) } label: {
                    Label("Convert to HEIC", systemImage: "photo")
                }
                Divider()
                Button { vm.convertImageFile(entry.path, format: .jpeg, stripMetadata: true) } label: {
                    Label("Save Clean Copy (Strip GPS / EXIF)", systemImage: "location.slash")
                }
            } label: {
                Label("Convert Image", systemImage: "wand.and.stars")
            }
        }
        Button { vm.copyPath(entry.path) } label: {
            Label("Copy as Path", systemImage: "link")
        }
        Menu {
            Button { vm.copyList(targets, style: .filenames) } label: {
                Label("Copy Filenames", systemImage: "doc.text")
            }
            Button { vm.copyList(targets, style: .fullPaths) } label: {
                Label("Copy Full Paths", systemImage: "link")
            }
            Button { vm.copyList(targets, style: .markdownLinks) } label: {
                Label("Copy Markdown Links", systemImage: "chevron.left.forwardslash.chevron.right")
            }
        } label: {
            Label(isMulti ? "Copy List (\(targets.count) Items)" : "Copy As…", systemImage: "list.bullet.clipboard")
        }
        if vm.clipboard != nil {
            Button { vm.pasteHere() } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
            }
        }
        if isMulti {
            Button { vm.openBatchRename(for: targets) } label: {
                Label("Batch Rename \(targets.count) Items…", systemImage: "pencil.and.list.clipboard")
            }
        } else {
            Button { vm.startRename(for: entry.path) } label: {
                Label("Rename", systemImage: "pencil")
            }
        }

        Divider()

        // 3. Finder File Actions (Duplicate, Compress, Share, Reveal)
        Button { vm.duplicateItems(targets) } label: {
            Label(isMulti ? "Duplicate \(targets.count) Items" : "Duplicate", systemImage: "plus.square.on.square")
        }
        Button { vm.compressItems(targets) } label: {
            Label(isMulti ? "Compress \(targets.count) Items" : "Compress \"\(entry.name)\"", systemImage: "doc.zipper")
        }
        Button { vm.shareItems(targets) } label: {
            Label("Share…", systemImage: "square.and.arrow.up")
        }
        Button { MacSystemActions.revealInFinder(targets) } label: {
            Label("Reveal in Finder", systemImage: "magnifyingglass")
        }

        Divider()

        // 4. Finder Color Tags (with real colored dot icons!)
        Menu {
            ForEach(FinderTag.allCases, id: \.self) { tag in
                Button {
                    vm.setTag(tag, for: targets)
                } label: {
                    Label {
                        Text(tag.label)
                    } icon: {
                        Image(nsImage: tag.menuDotImage(selected: currentTag == tag))
                    }
                }
            }
            Divider()
            Button { vm.setTag(nil, for: targets) } label: {
                Label("Clear Tag", systemImage: "xmark.circle")
            }
        } label: {
            Label("Tags", systemImage: "tag")
        }

        // 5. Delete (Trash + Permanent)
        Divider()
        Button(role: .destructive) {
            vm.trashSelection(paths: targets)
        } label: {
            Label(isMulti ? "Move \(targets.count) Items to Trash" : "Move to Trash", systemImage: "trash")
        }
        Button(role: .destructive) {
            vm.requestPermanentDelete(paths: targets)
        } label: {
            Label("Delete Immediately…", systemImage: "trash.slash")
        }

        // 6. Get Info / Properties (always anchored at bottom like Finder & Windows Explorer)
        Divider()
        Button { vm.showProperties(for: entry.path) } label: {
            Label("Get Info / Properties", systemImage: "info.circle")
        }
    }

    private func appMenuIcon(for appURL: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        let copy = icon.copy() as? NSImage ?? icon
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}

public struct EmptyCanvasContextMenu: View {
    @ObservedObject var vm: ExplorerViewModel

    public var body: some View {
        let tab = vm.currentTab

        // 1. New ▶ (Windows Explorer + Finder)
        Menu {
            Button { vm.openNewFolderModal() } label: {
                Label("Folder", systemImage: "folder.badge.plus")
            }
            Divider()
            Button { vm.createNewFile(stem: "Untitled", ext: "txt") } label: {
                Label("Text Document (.txt)", systemImage: "doc.text")
            }
            Button { vm.createNewFile(stem: "Untitled", ext: "md") } label: {
                Label("Markdown Document (.md)", systemImage: "doc.richtext")
            }
        } label: {
            Label("New", systemImage: "plus")
        }
        if vm.clipboard != nil {
            Button { vm.pasteHere() } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
            }
        }

        Divider()

        // 2. View ▶ & Sort By ▶ (Windows Explorer + Finder)
        Menu {
            ForEach(ViewMode.allCases, id: \.self) { mode in
                Button {
                    vm.setViewMode(mode)
                } label: {
                    if tab?.viewMode == mode {
                        Label(mode.rawValue, systemImage: "checkmark")
                    } else {
                        Label(mode.rawValue, systemImage: mode.sfSymbol)
                    }
                }
            }
        } label: {
            Label("View", systemImage: "square.grid.2x2")
        }
        Menu {
            ForEach([SortKey.name, .modified, .kind, .size], id: \.self) { key in
                Button {
                    vm.setSort(key)
                } label: {
                    if tab?.sortKey == key {
                        Label(key.rawValue.capitalized, systemImage: tab?.sortOrder == .asc ? "chevron.up" : "chevron.down")
                    } else {
                        Text(key.rawValue.capitalized)
                    }
                }
            }
        } label: {
            Label("Sort By", systemImage: "arrow.up.arrow.down")
        }
        Button { vm.toggleHiddenFiles() } label: {
            Label(tab?.showHidden == true ? "Hide Hidden Files" : "Show Hidden Files", systemImage: tab?.showHidden == true ? "eye.slash" : "eye")
        }
        Menu {
            BarsVisibilityMenuItems(vm: vm)
        } label: {
            Label("Toolbars & Bars", systemImage: "menubar.rectangle")
        }
        Button { vm.reload() } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }

        Divider()

        // 3. Tools & Folder Properties
        Button { vm.openTerminalHere() } label: {
            Label("Open in Terminal", systemImage: "terminal")
        }
        if let dir = tab?.currentDir {
            Button { MacSystemActions.revealInFinder([dir]) } label: {
                Label("Reveal in Finder", systemImage: "magnifyingglass")
            }
            Button { vm.copyPath(dir) } label: {
                Label("Copy Folder Path", systemImage: "link")
            }
        }
        Button { vm.openAIModal() } label: {
            Label("AI File Assistant…", systemImage: "sparkles")
        }
        Button { vm.openStorageBreakdown() } label: {
            Label("Storage Breakdown…", systemImage: "chart.pie")
        }

        if let dir = tab?.currentDir {
            Divider()
            Button { vm.showProperties(for: dir) } label: {
                Label("Get Info / Properties", systemImage: "info.circle")
            }
        }
    }
}

private final class DiskThumbBox: ObservableObject {
    @Published var image: NSImage? = nil
    var loadedPath: String = ""
}

@MainActor
private struct GridItemCardView: View {
    @ObservedObject var vm: ExplorerViewModel
    let entry: FileEntry
    let index: Int
    let cardWidth: CGFloat
    let isSelected: Bool
    let tag: FinderTag?
    let palette: Palette

    @FocusState private var renameFocused: Bool
    @StateObject private var thumb = DiskThumbBox()
    @StateObject private var hover = RowHoverBox()

    var body: some View {
        let isRenaming = (vm.renameState?.target == entry.path)
        let supportsThumb = !entry.isDir && DiskThumbnailCache.supportsThumbnail(extLower: entry.extensionLower)
        let isVideoThumb = entry.kind == .video && supportsThumb
        let thumbW = max(64, cardWidth - 22)
        let thumbH = (thumbW * 0.78).rounded()
        let appIconSize = min(96, max(36, (thumbH * 0.76).rounded()))
        let symbolSize = min(64, max(24, (thumbH * 0.42).rounded()))
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                if let img = thumb.image {
                    ZStack(alignment: .bottomTrailing) {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: thumbW, height: thumbH)
                            .clipShape(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                    .stroke(palette.imageOutline, lineWidth: 1)
                            )
                            .shadow(color: Color.black.opacity(0.08), radius: 3, y: 1)
                        if isVideoThumb {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(Circle().fill(.ultraThinMaterial))
                                .background(Circle().fill(Color.black.opacity(0.45)))
                                .padding(4)
                        }
                    }
                    .frame(height: thumbH)
                } else if !entry.isDir && DiskThumbnailCache.supportsAppIcon(extLower: entry.extensionLower) {
                    AppBundleIconView(
                        url: entry.path,
                        size: appIconSize,
                        fallbackSymbol: entry.kind.sfSymbol,
                        fallbackColor: palette.color(for: entry.kind)
                    )
                    .frame(width: thumbW, height: thumbH)
                } else if palette.iconStyle == .windowsExplorer {
                    WindowsExplorerIconView(isDir: entry.isDir, kind: entry.kind, size: symbolSize)
                        .frame(width: thumbW, height: thumbH)
                } else {
                    Image(systemName: entry.kind.sfSymbol)
                        .font(.system(size: symbolSize, weight: .light))
                        .foregroundStyle(palette.color(for: entry.kind))
                        .frame(width: thumbW, height: thumbH)
                }
                if let tag {
                    Circle()
                        .fill(tag.color)
                        .frame(width: 8, height: 8)
                        .offset(x: 4, y: 2)
                }
            }

            if isRenaming {
                TextField("", text: Binding(
                    get: { vm.renameState?.draft ?? entry.name },
                    set: { vm.renameState?.draft = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .font(AppFonts.ui(11.5))
                .multilineTextAlignment(.center)
                .focused($renameFocused)
                .onAppear {
                    DispatchQueue.main.async { renameFocused = true }
                }
                .onSubmit { vm.commitRename() }
                .onExitCommand { vm.cancelRename() }
                .frame(minHeight: 32)
            } else {
                Text(entry.name)
                    .font(AppFonts.ui(12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 32, alignment: .top)
            }

            HStack(spacing: 4) {
                if entry.isCloudOnly {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.accent)
                }
                Text(entry.isDir ? "Folder" : (entry.isCloudOnly && entry.size == 0 ? "iCloud" : formatSize(entry.size)))
                    .font(AppFonts.mono(10))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .fill(isSelected ? palette.bgSelected : (hover.isHovered ? palette.bgHover.opacity(0.45) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .stroke(isSelected ? palette.accent : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .accessibilityLabel(entry.name)
        .onHover { hovering in
            hover.isHovered = hovering
        }
        .help(entry.name)
        .accessibilityLabel(entry.name)
        .onTapGesture(count: 2) {
            guard !isRenaming else { return }
            vm.activateEntry(entry)
        }
        .onTapGesture(count: 1) {
            guard !isRenaming else { return }
            let mods = NSEvent.modifierFlags
            vm.selectRow(index, command: mods.contains(.command), shift: mods.contains(.shift))
        }
        .contextMenu {
            FileContextMenu(vm: vm, entry: entry)
        }
        .background(
            GeometryReader { g in
                Color.clear.preference(
                    key: MarqueeItemFrameKey.self,
                    value: [entry.path: g.frame(in: .named("marqueeSpace"))]
                )
            }
        )
        .draggable(entry.path)
        .dropDestination(for: URL.self) { urls, _ in
            guard entry.isDir else { return false }
            vm.dropMove(urls: urls, into: entry.path)
            return true
        }
        .onDisappear {
            if supportsThumb {
                DiskThumbnailCache.shared.cancelLoad(for: entry.path)
            }
        }
        .task(id: entry.path) {
            guard supportsThumb else { return }
            if thumb.loadedPath == entry.path.path, thumb.image != nil { return }
            if let hit = DiskThumbnailCache.shared.cached(for: entry.path) {
                thumb.loadedPath = entry.path.path
                thumb.image = hit
                return
            }
            let img = await DiskThumbnailCache.shared.loadThumbnail(for: entry.path)
            if !Task.isCancelled, let img {
                thumb.loadedPath = entry.path.path
                thumb.image = img
            }
        }
    }
}

/// Shared thumbnail size slider control for Grid view and Photos Library header bars.
@MainActor
struct ThumbnailSizeControlView: View {
    @ObservedObject var vm: ExplorerViewModel
    let palette: Palette

    var body: some View {
        let atMin = vm.thumbnailSize <= ExplorerViewModel.thumbnailSizeRange.lowerBound
        let atMax = vm.thumbnailSize >= ExplorerViewModel.thumbnailSizeRange.upperBound
        let isDefault = vm.thumbnailSize == ExplorerViewModel.defaultThumbnailSize

        HStack(spacing: 6) {
            Button {
                vm.decreaseThumbnailSize()
            } label: {
                Image(systemName: "photo")
                    .font(.system(size: 10))
                    .foregroundStyle(atMin ? palette.textMuted.opacity(0.45) : palette.textSecondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(atMin)
            .help("Smaller thumbnails")
            .accessibilityLabel("Decrease Thumbnail Size")

            Slider(
                value: Binding(
                    get: { vm.thumbnailSize },
                    set: { vm.setThumbnailSize($0) }
                ),
                in: ExplorerViewModel.thumbnailSizeRange
            )
            .controlSize(.mini)
            .frame(width: 96)
            .help("Thumbnail size: \(Int(vm.thumbnailSize)) px (or ⌘ + Scroll)")
            .accessibilityLabel("Thumbnail Size")

            Button {
                vm.increaseThumbnailSize()
            } label: {
                Image(systemName: "photo.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(atMax ? palette.textMuted.opacity(0.45) : palette.textSecondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(atMax)
            .help("Larger thumbnails")
            .accessibilityLabel("Increase Thumbnail Size")

            Button {
                vm.resetThumbnailSize()
            } label: {
                Text("\(Int(vm.thumbnailSize))px")
                    .font(AppFonts.mono(10.5))
                    .monospacedDigit()
                    .foregroundStyle(isDefault ? palette.textMuted : palette.accent)
                    .frame(minWidth: 34, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isDefault)
            .help("Thumbnail size \(Int(vm.thumbnailSize))px (Click to reset to \(Int(ExplorerViewModel.defaultThumbnailSize))px)")
            .accessibilityLabel("Reset Thumbnail Size")
        }
        .fixedSize()
    }
}
