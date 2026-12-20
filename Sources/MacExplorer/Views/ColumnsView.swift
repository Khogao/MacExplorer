import SwiftUI

public struct ColumnsView: View {
    @ObservedObject var vm: ExplorerViewModel

    public var body: some View {
        let p = vm.palette
        guard let tab = vm.currentTab else { return AnyView(EmptyView()) }
        let segments = breadcrumbSegments(for: tab.currentDir)
        let columns = Array(segments.suffix(8))
        let activePath = tab.currentDir.standardizedFileURL.path
        let baseColumnWidth: CGFloat = 220

        return AnyView(
            GeometryReader { geo in
                let ancestorWidth = CGFloat(max(0, columns.count - 1)) * baseColumnWidth
                let rightmostWidth = max(baseColumnWidth, geo.size.width - ancestorWidth)

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(spacing: 0) {
                            ForEach(Array(columns.enumerated()), id: \.element.1.path) { idx, seg in
                                let dirURL = seg.1.standardizedFileURL
                                let isLast = (idx == columns.count - 1)
                                let colWidth = isLast ? rightmostWidth : baseColumnWidth
                                let nextPath = (idx + 1 < columns.count) ? columns[idx + 1].1.standardizedFileURL : nil
                                let entries = (dirURL == tab.currentDir.standardizedFileURL)
                                    ? tab.filteredEntries
                                    : (vm.columnCache[dirURL] ?? [])

                                VStack(alignment: .leading, spacing: 0) {
                                    HStack {
                                        Text(seg.0)
                                            .font(AppFonts.ui(11.5, weight: .semibold))
                                            .foregroundStyle(isLast ? p.textPrimary : p.textSecondary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(entries.count)")
                                            .font(AppFonts.mono(10))
                                            .foregroundStyle(p.textMuted)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(p.bgToolbar)
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(p.border).frame(height: 1)
                                    }

                                    ScrollViewReader { vProxy in
                                        ScrollView(.vertical) {
                                            if entries.isEmpty && isLast {
                                                VStack(spacing: 6) {
                                                    Image(systemName: tab.filterText.isEmpty ? "folder" : "line.3.horizontal.decrease.circle")
                                                        .font(.system(size: 20))
                                                        .foregroundStyle(p.textMuted.opacity(0.6))
                                                    Text(tab.filterText.isEmpty ? "Empty folder" : "No items match \"\(tab.filterText)\"")
                                                        .font(AppFonts.ui(11.5))
                                                        .foregroundStyle(p.textMuted)
                                                        .multilineTextAlignment(.center)
                                                        .padding(.horizontal, 8)
                                                }
                                                .frame(maxWidth: .infinity)
                                                .padding(.top, 36)
                                            } else {
                                                LazyVStack(spacing: 1) {
                                                    ForEach(entries) { entry in
                                                        let isAncestor = (nextPath == entry.path)
                                                        let isFocused = (tab.focusedEntry?.path == entry.path)
                                                        ColumnEntryRowView(
                                                            vm: vm,
                                                            entry: entry,
                                                            dirURL: dirURL,
                                                            tab: tab,
                                                            isFocused: isFocused,
                                                            isAncestor: isAncestor,
                                                            palette: p
                                                        )
                                                        .id(entry.id)
                                                    }
                                                }
                                                .padding(4)
                                            }
                                        }
                                        .onChange(of: tab.focusedIndex) { _, newFocus in
                                            guard isLast,
                                                  let focusIdx = newFocus,
                                                  focusIdx >= 0,
                                                  focusIdx < entries.count else { return }
                                            vProxy.scrollTo(entries[focusIdx].id, anchor: nil)
                                        }
                                    }
                                }
                                .frame(width: colWidth)
                                .background(p.bgCanvas)
                                .overlay(alignment: .trailing) {
                                    if !isLast {
                                        Rectangle().fill(p.border).frame(width: 1)
                                    }
                                }
                                .id(dirURL.path)
                                .onAppear {
                                    vm.requestColumnDir(dirURL)
                                }
                            }

                            Color.clear
                                .frame(width: 1, height: 1)
                                .id("__columns_tail__")
                        }
                    }
                    .background(p.bgCanvas)
                    .onAppear {
                        DispatchQueue.main.async {
                            proxy.scrollTo("__columns_tail__", anchor: .trailing)
                        }
                    }
                    .onChange(of: activePath) { _, _ in
                        DispatchQueue.main.async {
                            withAnimation(.easeOut(duration: 0.18)) {
                                proxy.scrollTo("__columns_tail__", anchor: .trailing)
                            }
                        }
                    }
                }
            }
        )
    }
}

@MainActor
private struct ColumnEntryRowView: View {
    @ObservedObject var vm: ExplorerViewModel
    let entry: FileEntry
    let dirURL: URL
    let tab: TabState
    let isFocused: Bool
    let isAncestor: Bool
    let palette: Palette

    @FocusState private var renameFocused: Bool

    var body: some View {
        let isRenaming = (vm.renameState?.target == entry.path)
        let rowFill: Color = isFocused ? palette.bgSelected : (isAncestor ? palette.bgHover : Color.clear)
        HStack(spacing: 6) {
            EntryIconView(entry: entry, iconSize: 16, symbolSize: 12.5, frameWidth: 16, palette: palette)

            if isRenaming {
                TextField("", text: Binding(
                    get: { vm.renameState?.draft ?? entry.name },
                    set: { vm.renameState?.draft = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .font(AppFonts.ui(12))
                .focused($renameFocused)
                .onAppear {
                    DispatchQueue.main.async { renameFocused = true }
                }
                .onSubmit { vm.commitRename() }
                .onExitCommand { vm.cancelRename() }
            } else {
                Text(entry.name)
                    .font(AppFonts.ui(12.5, weight: (isFocused || isAncestor) ? .semibold : .regular))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if entry.isCloudOnly {
                    Image(systemName: "icloud.and.arrow.down")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.accent)
                        .help("Stored in iCloud — double-click to download")
                        .accessibilityLabel("Stored in iCloud")
                }
            }

            Spacer(minLength: 4)
            if entry.isDir && !isRenaming {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isFocused ? palette.accent : palette.textMuted)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                .fill(rowFill)
        )
        .contentShape(Rectangle())
        .help(entry.name)
        .accessibilityLabel(entry.name)
        .onTapGesture(count: 2) {
            guard !isRenaming else { return }
            vm.activateEntry(entry)
        }
        .onTapGesture(count: 1) {
            guard !isRenaming else { return }
            if entry.isDir {
                vm.navigate(to: entry.path)
            } else {
                if dirURL == tab.currentDir.standardizedFileURL,
                   let row = tab.filteredEntries.firstIndex(where: { $0.path == entry.path }) {
                    vm.selectRow(row)
                } else {
                    vm.navigate(to: dirURL, selectAfterLoad: entry.path)
                }
            }
        }
        .contextMenu {
            FileContextMenu(vm: vm, entry: entry)
        }
    }
}
