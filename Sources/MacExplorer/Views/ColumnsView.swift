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
                                            .foregroundStyle(p.textSecondary)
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

                                    ScrollView(.vertical) {
                                        if entries.isEmpty && isLast {
                                            VStack(spacing: 6) {
                                                Image(systemName: "folder")
                                                    .font(.system(size: 20))
                                                    .foregroundStyle(p.textMuted.opacity(0.6))
                                                Text("Empty folder")
                                                    .font(AppFonts.ui(11.5))
                                                    .foregroundStyle(p.textMuted)
                                            }
                                            .frame(maxWidth: .infinity)
                                            .padding(.top, 36)
                                        } else {
                                            LazyVStack(spacing: 1) {
                                                ForEach(entries) { entry in
                                                    let isAncestor = (nextPath == entry.path)
                                                    let isFocused = (tab.focusedEntry?.path == entry.path)
                                                    let highlight = isAncestor || isFocused
                                                    HStack(spacing: 6) {
                                                        Image(systemName: entry.kind.sfSymbol)
                                                            .font(.system(size: 12.5))
                                                            .foregroundStyle(p.color(for: entry.kind))
                                                            .frame(width: 16)
                                                        Text(entry.name)
                                                            .font(AppFonts.ui(12.5, weight: highlight ? .semibold : .regular))
                                                            .foregroundStyle(p.textPrimary)
                                                            .lineLimit(1)
                                                        Spacer()
                                                        if entry.isDir {
                                                            Image(systemName: "chevron.right")
                                                                .font(.system(size: 9.5, weight: .semibold))
                                                                .foregroundStyle(p.textMuted)
                                                        }
                                                    }
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 5)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                                            .fill(highlight ? p.bgSelected : Color.clear)
                                                    )
                                                    .contentShape(Rectangle())
                                                    .onTapGesture(count: 2) {
                                                        vm.activateEntry(entry)
                                                    }
                                                    .onTapGesture(count: 1) {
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
                                            .padding(4)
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
