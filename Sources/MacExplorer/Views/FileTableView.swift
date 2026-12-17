import SwiftUI
import AppKit

public struct FileTableView: View {
    @ObservedObject var vm: ExplorerViewModel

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
            return AnyView(
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(p.warning)
                    Text(err)
                        .font(AppFonts.ui(13))
                        .foregroundStyle(p.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    HStack(spacing: 10) {
                        Button("Retry") { vm.reload() }
                        Button("Go Up") { vm.goUp() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
            )
        }

        if tab.filteredEntries.isEmpty {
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

        switch tab.viewMode {
        case .details:
            return AnyView(detailsList(tab: tab, palette: p))
        case .grid:
            return AnyView(gridView(tab: tab, palette: p))
        case .columns:
            return AnyView(ColumnsView(vm: vm))
        }
    }

    private func detailsList(tab: TabState, palette p: Palette) -> some View {
        VStack(spacing: 0) {
            // Sortable column header bar
            HStack(spacing: 8) {
                sortHeader("Name", key: .name, tab: tab, palette: p)
                    .frame(maxWidth: .infinity, alignment: .leading)
                sortHeader("Modified", key: .modified, tab: tab, palette: p)
                    .frame(width: 132, alignment: .leading)
                sortHeader("Kind", key: .kind, tab: tab, palette: p)
                    .frame(width: 96, alignment: .leading)
                sortHeader("Size", key: .size, tab: tab, palette: p)
                    .frame(width: 84, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(p.bgToolbar)
            .overlay(alignment: .bottom) {
                Rectangle().fill(p.border).frame(height: 1)
            }

            // Virtualized rows
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 1) {
                        let _ = vm.tagVersion
                        ForEach(Array(tab.filteredEntries.enumerated()), id: \.element.id) { index, entry in
                            FileRowView(
                                vm: vm,
                                entry: entry,
                                index: index,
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

    private func gridView(tab: TabState, palette p: Palette) -> some View {
        let cols = [GridItem(.adaptive(minimum: 118, maximum: 148), spacing: 10)]
        return ScrollView(.vertical) {
            LazyVGrid(columns: cols, spacing: 10) {
                let _ = vm.tagVersion
                ForEach(Array(tab.filteredEntries.enumerated()), id: \.element.id) { index, entry in
                    let isSelected = tab.selectedPaths.contains(entry.path)
                    let tag = vm.tag(for: entry.path)
                    VStack(spacing: 6) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: entry.kind.sfSymbol)
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(p.color(for: entry.kind))
                                .frame(width: 54, height: 48)
                            if let tag {
                                Circle()
                                    .fill(tag.color)
                                    .frame(width: 8, height: 8)
                                    .offset(x: 4, y: 2)
                            }
                        }
                        Text(entry.name)
                            .font(AppFonts.ui(12, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(p.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .frame(height: 32, alignment: .top)
                        Text(entry.isDir ? "Folder" : formatSize(entry.size))
                            .font(AppFonts.mono(10))
                            .foregroundStyle(p.textMuted)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                            .fill(isSelected ? p.bgSelected : p.bgCard.opacity(0.45))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                            .stroke(isSelected ? p.accent : p.border.opacity(0.6), lineWidth: isSelected ? 1.5 : 1)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        vm.activateEntry(entry)
                    }
                    .onTapGesture(count: 1) {
                        let mods = NSEvent.modifierFlags
                        vm.selectRow(index, command: mods.contains(.command), shift: mods.contains(.shift))
                    }
                    .contextMenu {
                        FileContextMenu(vm: vm, entry: entry)
                    }
                    .draggable(entry.path)
                    .dropDestination(for: URL.self) { urls, _ in
                        guard entry.isDir else { return false }
                        vm.dropMove(urls: urls, into: entry.path)
                        return true
                    }
                }
            }
            .padding(12)
        }
        .background(p.bgCanvas)
        .contextMenu {
            EmptyCanvasContextMenu(vm: vm)
        }
        .dropDestination(for: URL.self) { urls, _ in
            vm.dropMove(urls: urls, into: tab.currentDir)
            return true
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
        }
        .buttonStyle(.plain)
    }
}

private final class RowHoverBox: ObservableObject {
    @Published var isHovered = false
}

private struct FileRowView: View {
    @ObservedObject var vm: ExplorerViewModel
    let entry: FileEntry
    let index: Int
    let isSelected: Bool
    let isFocused: Bool
    let tag: FinderTag?
    let palette: Palette

    @StateObject private var hover = RowHoverBox()

    var body: some View {
        let isHovered = hover.isHovered
        let isRenaming = vm.renameState?.target == entry.path
        HStack(spacing: 8) {
            Image(systemName: entry.kind.sfSymbol)
                .font(.system(size: 13.5))
                .foregroundStyle(palette.color(for: entry.kind))
                .frame(width: 18)

            if isRenaming {
                TextField("", text: Binding(
                    get: { vm.renameState?.draft ?? entry.name },
                    set: { vm.renameState?.draft = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .font(AppFonts.ui(12.5))
                .onSubmit { vm.commitRename() }
                .onExitCommand { vm.cancelRename() }
            } else {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .font(AppFonts.ui(12.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(entry.isHidden ? palette.textMuted : palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let tag {
                        Circle()
                            .fill(tag.color)
                            .frame(width: 7, height: 7)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Text(formatDate(entry.modified))
                .font(AppFonts.mono(11))
                .foregroundStyle(palette.textMuted)
                .frame(width: 132, alignment: .leading)

            Text(entry.isDir ? "Folder" : (entry.extensionLower.isEmpty ? entry.kind.label : entry.extensionLower.uppercased()))
                .font(AppFonts.ui(11.5))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
                .frame(width: 96, alignment: .leading)

            Text(entry.isDir ? "—" : formatSize(entry.size))
                .font(AppFonts.mono(11.5))
                .foregroundStyle(palette.textSecondary)
                .frame(width: 84, alignment: .trailing)
        }
        .padding(.horizontal, 8)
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
        .onHover { hovering in
            hover.isHovered = hovering
        }
        .onTapGesture(count: 2) {
            vm.activateEntry(entry)
        }
        .onTapGesture(count: 1) {
            let mods = NSEvent.modifierFlags
            vm.selectRow(index, command: mods.contains(.command), shift: mods.contains(.shift))
        }
        .contextMenu {
            FileContextMenu(vm: vm, entry: entry)
        }
        .draggable(entry.path)
        .dropDestination(for: URL.self) { urls, _ in
            guard entry.isDir else { return false }
            vm.dropMove(urls: urls, into: entry.path)
            return true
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

        Button(entry.isDir ? "Open Folder" : "Open") {
            vm.activateEntry(entry)
        }
        if entry.isDir {
            Button("Open in New Tab") { vm.openNewTab(dir: entry.path) }
            Button(vm.isPinned(entry.path) ? "Unpin from Favorites" : "Pin to Favorites") {
                vm.togglePin(entry.path)
            }
            Button("Open Terminal Here") { vm.openTerminalHere(dir: entry.path) }
        }
        Button("Quick Look (Space)") {
            vm.requestPreview(for: entry.path)
            vm.quickLookOpen = true
        }
        Button("Native macOS Quick Look") {
            NativeQuickLookController.shared.toggle(for: targets)
        }
        Button("Reveal in Finder") {
            MacSystemActions.revealInFinder(targets)
        }

        Divider()

        Button("Copy") { vm.copySelection(paths: targets) }
        Button("Cut") { vm.cutSelection(paths: targets) }
        if vm.clipboard != nil {
            Button("Paste Here") { vm.pasteHere() }
        }
        Button("Rename") { vm.startRename(for: entry.path) }
        Button("Copy Path") { vm.copyPath(entry.path) }

        Divider()

        Menu("Finder Tag") {
            ForEach(FinderTag.allCases, id: \.self) { tag in
                Button(tag.label) { vm.setTag(tag, for: targets) }
            }
            Divider()
            Button("Clear Tag") { vm.setTag(nil, for: targets) }
        }

        Button("Get Info / Properties") { vm.showProperties(for: entry.path) }

        Divider()

        Button("Move to Trash", role: .destructive) { vm.trashSelection(paths: targets) }
        Button("Delete Permanently…", role: .destructive) { vm.requestPermanentDelete(paths: targets) }
    }
}

public struct EmptyCanvasContextMenu: View {
    @ObservedObject var vm: ExplorerViewModel

    public var body: some View {
        Button("New Folder") { vm.openNewFolderModal() }
        if vm.clipboard != nil {
            Button("Paste Here") { vm.pasteHere() }
        }
        Button("Open Terminal Here") { vm.openTerminalHere() }
        Divider()
        Button("Toggle Hidden Files") { vm.toggleHiddenFiles() }
        Button("Reload Folder") { vm.reload() }
        Divider()
        Button("AI File Assistant…") { vm.openAIModal() }
    }
}
