import SwiftUI

private final class SearchOverlayResizeState: ObservableObject {
    var startWidth: CGFloat? = nil
    var startHeight: CGFloat? = nil
}

public struct SearchOverlayView: View {
    @ObservedObject var vm: ExplorerViewModel
    @StateObject private var resizeState = SearchOverlayResizeState()
    @FocusState private var inputFocused: Bool

    public var body: some View {
        let p = vm.palette
        GeometryReader { geo in
            let maxW = max(560, geo.size.width - 48)
            let maxH = max(300, geo.size.height - 96)
            let effectiveW = min(vm.searchOverlayWidth, maxW)
            let effectiveH = min(vm.searchOverlayHeight, maxH)

            ZStack(alignment: .top) {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture { vm.closeSearchOverlay() }

                VStack(alignment: .leading, spacing: 10) {
                // Header status line
                HStack(spacing: 8) {
                    Text("Instant Search")
                        .font(AppFonts.ui(12, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .fixedSize()

                    Picker("", selection: Binding(
                        get: { vm.searchMode },
                        set: { vm.setSearchMode($0) }
                    )) {
                        ForEach(GlobalSearchMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 280)
                    .labelsHidden()
                    .accessibilityLabel("Search Scope")

                    if vm.searchMode == .filename {
                        Text("\(vm.indexedCount.formatted()) indexed")
                            .font(AppFonts.ui(11.5))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else if let folder = vm.currentTab?.title {
                        Text("in \(folder)")
                            .font(AppFonts.ui(11.5))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    if !vm.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                        let count = vm.searchMode == .content ? vm.contentSearchResults.count : vm.searchResults.count
                        Text("· \(count) hits (\(vm.searchElapsedMs) ms)")
                            .font(AppFonts.mono(11))
                            .foregroundStyle(p.success)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 4)

                    Text("Esc")
                        .font(AppFonts.mono(10))
                        .foregroundStyle(p.textMuted)
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgCanvas))
                }

                // Search input
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(p.accent)

                    TextField(
                        vm.searchMode == .currentFolder
                            ? "Search folder & subfolders by name or type (e.g. video files, pdf, ảnh, report)…"
                            : vm.searchMode == .filename
                            ? "Search across Mac by filename or type (e.g. video files, package swift)…"
                            : "Search inside text files in current folder (code, markdown, json, csv, html)…",
                        text: Binding(
                            get: { vm.searchQuery },
                            set: { newVal in
                                guard newVal != vm.searchQuery else { return }
                                vm.runGlobalSearch(newVal)
                            }
                        )
                    )
                    .textFieldStyle(.plain)
                    .font(AppFonts.ui(15))
                    .foregroundStyle(p.textPrimary)
                    .focused($inputFocused)
                    .onSubmit {
                        if vm.searchMode != .content {
                            if vm.searchSelectedIndex < vm.searchResults.count {
                                vm.jumpToSearchResult(vm.searchResults[vm.searchSelectedIndex])
                            }
                        } else if vm.searchSelectedIndex < vm.contentSearchResults.count {
                            vm.jumpToContentHit(vm.contentSearchResults[vm.searchSelectedIndex])
                        }
                    }

                    if !vm.searchQuery.isEmpty {
                        Button {
                            vm.runGlobalSearch("")
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(p.textMuted)
                        }
                        .buttonStyle(.plain)
                        .help("Clear Search")
                        .accessibilityLabel("Clear Search")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCanvas))
                .overlay(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).stroke(p.borderControl, lineWidth: 1))

                Divider().overlay(p.border)

                // Results list
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        if vm.searchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                            Text(
                                vm.searchMode == .currentFolder
                                    ? "Search recursively in this folder & all subfolders. Try \"video files\", \"audio\", \"images\", \"pdf\", or any filename keyword. ↑↓ to navigate, Enter to jump."
                                    : vm.searchMode == .filename
                                    ? "Start typing to search across your Mac instantly (Fast Index + Spotlight). ↑↓ to navigate, Enter to jump, Esc to close."
                                    : "Type 2+ characters to find a phrase in file names and inside text, Word, Excel, PowerPoint & PDF files in this folder and subfolders (case-insensitive; skips secrets & build dirs)."
                            )
                                .font(AppFonts.ui(12.5))
                                .foregroundStyle(p.textMuted)
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else if vm.searchMode == .content {
                            if vm.contentSearchResults.isEmpty {
                                Text("No matching content found in this folder.")
                                    .font(AppFonts.ui(12.5))
                                    .foregroundStyle(p.textMuted)
                                    .padding(.vertical, 12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                LazyVStack(spacing: 3) {
                                    ForEach(Array(vm.contentSearchResults.enumerated()), id: \.element.id) { idx, hit in
                                        let selected = idx == vm.searchSelectedIndex
                                        HStack(spacing: 10) {
                                            Text(hit.isNameMatch ? "Name" : "L\(hit.lineNumber)")
                                                .font(AppFonts.mono(10.5, weight: .bold))
                                                .foregroundStyle(p.accent)
                                                .frame(width: 42, alignment: .leading)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(hit.relativePath)
                                                    .font(AppFonts.ui(12.5, weight: .semibold))
                                                    .foregroundStyle(p.textPrimary)
                                                    .lineLimit(1)
                                                Text(hit.isNameMatch ? "File name matches" : hit.snippet)
                                                    .font(AppFonts.mono(10.5))
                                                    .foregroundStyle(p.textSecondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(selected ? p.bgSelected : Color.clear))
                                        .overlay(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).stroke(selected ? p.accent : Color.clear, lineWidth: 1.2))
                                        .contentShape(Rectangle())
                                        .id(idx)
                                        .onTapGesture {
                                            vm.jumpToContentHit(hit)
                                        }
                                    }
                                }
                            }
                        } else if vm.searchResults.isEmpty {
                            Text("No matching files found.")
                                .font(AppFonts.ui(12.5))
                                .foregroundStyle(p.textMuted)
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            LazyVStack(spacing: 3) {
                                ForEach(Array(vm.searchResults.enumerated()), id: \.element.id) { idx, item in
                                    let selected = idx == vm.searchSelectedIndex
                                    let itemKind = classifyFile(isDir: item.isDir, extLower: item.url.pathExtension.lowercased())
                                    let subtitle: String = {
                                        let parentPath = item.url.deletingLastPathComponent().path
                                        if vm.searchMode == .currentFolder,
                                           let rootPath = vm.currentTab?.currentDir.standardizedFileURL.path,
                                           parentPath.hasPrefix(rootPath) {
                                            let rel = String(parentPath.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                                            return rel.isEmpty ? "In current folder" : rel
                                        }
                                        return parentPath
                                    }()
                                    let isChecked = !item.isDir && vm.searchCheckedPaths.contains(item.url.path)
                                    HStack(spacing: 10) {
                                        if !item.isDir {
                                            Button {
                                                vm.toggleSearchCheck(item)
                                            } label: {
                                                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                                    .font(.system(size: 13.5))
                                                    .foregroundStyle(isChecked ? p.accent : p.textMuted)
                                            }
                                            .buttonStyle(.plain)
                                            .frame(width: 18, alignment: .center)
                                            .help(isChecked ? "Uncheck \(item.name)" : "Check \(item.name) for export")
                                            .accessibilityLabel(isChecked ? "Uncheck \(item.name)" : "Check \(item.name)")
                                        } else {
                                            Color.clear.frame(width: 18, height: 14)
                                        }

                                        Image(systemName: itemKind.sfSymbol)
                                            .font(.system(size: 13))
                                            .foregroundStyle(p.color(for: itemKind))
                                            .frame(width: 20, alignment: .center)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name)
                                                .font(AppFonts.ui(13, weight: .semibold))
                                                .foregroundStyle(p.textPrimary)
                                                .lineLimit(1)
                                            Text(subtitle)
                                                .font(AppFonts.mono(10.5))
                                                .foregroundStyle(p.textMuted)
                                                .lineLimit(1)
                                                .truncationMode(.head)
                                        }
                                        Spacer()
                                        if let sz = item.fileSize, !item.isDir {
                                            Text(formatSize(sz))
                                                .font(AppFonts.mono(10.5))
                                                .foregroundStyle(p.textMuted)
                                                .fixedSize()
                                        }
                                        if item.fromSpotlight {
                                            Text("Spotlight")
                                                .font(AppFonts.mono(9.5))
                                                .foregroundStyle(p.textMuted)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(RoundedRectangle(cornerRadius: 4).fill(p.bgCanvas))
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                            .fill(selected ? p.bgSelected : Color.clear)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                            .stroke(selected ? p.accent : Color.clear, lineWidth: 1.2)
                                    )
                                    .contentShape(Rectangle())
                                    .id(idx)
                                    .onTapGesture {
                                        vm.jumpToSearchResult(item)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .onChange(of: vm.searchSelectedIndex) { _, newIdx in
                        proxy.scrollTo(newIdx, anchor: nil)
                    }
                }

                // Bottom action bar: Check All + Export Playlist (.m3u8) + Export HTML List + Corner Resize Grip
                Divider().overlay(p.border)
                HStack(spacing: 8) {
                    if vm.searchMode != .content && !vm.searchFileResults.isEmpty {
                        Button {
                            vm.toggleSelectAllSearchFiles()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: vm.allSearchFilesChecked ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(vm.allSearchFilesChecked ? p.accent : p.textMuted)
                                Text(vm.allSearchFilesChecked ? "Clear" : "Select All")
                                    .font(AppFonts.ui(11.5, weight: .medium))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(p.bgCanvas))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.borderControl, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help("Toggle checkboxes for all files in results")
                        .accessibilityLabel(vm.allSearchFilesChecked ? "Clear all checked files" : "Select all files")

                        let checkedCount = vm.searchCheckedPaths.count
                        let exportCount = checkedCount > 0 ? checkedCount : vm.searchFileResults.count
                        Text(checkedCount > 0 ? "\(checkedCount) checked" : "\(exportCount) files")
                            .font(AppFonts.mono(11))
                            .foregroundStyle(checkedCount > 0 ? p.accent : p.textMuted)
                            .lineLimit(1)
                            .fixedSize()

                        Spacer(minLength: 4)

                        Button {
                            vm.exportSearchResultsAsM3U8()
                        } label: {
                            Label("Playlist (.m3u8)", systemImage: "music.note.list")
                                .font(AppFonts.ui(11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Export \(exportCount) file(s) as M3U8 playlist (VLC / IINA)")
                        .accessibilityLabel("Export Playlist M3U8")

                        Button {
                            vm.exportSearchResultsAsHTML()
                        } label: {
                            Label("HTML List", systemImage: "doc.richtext")
                                .font(AppFonts.ui(11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)
                        .controlSize(.small)
                        .help("Export \(exportCount) file(s) as interactive HTML catalog")
                        .accessibilityLabel("Export HTML List")
                    } else {
                        Text("Drag corner grip to resize · Double-click to reset")
                            .font(AppFonts.ui(11))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }

                    // Bottom-right corner resize grip
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.textMuted)
                        .frame(width: 24, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(p.bgCanvas))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.borderControl, lineWidth: 1))
                        .contentShape(Rectangle())
                        .help("Drag to resize search window (double-click to reset)")
                        .accessibilityLabel("Resize search window")
                        .onTapGesture(count: 2) {
                            vm.resetSearchOverlaySize()
                        }
                        .gesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                                .onChanged { value in
                                    if resizeState.startWidth == nil {
                                        resizeState.startWidth = effectiveW
                                        resizeState.startHeight = effectiveH
                                    }
                                    let baseW = resizeState.startWidth ?? effectiveW
                                    let baseH = resizeState.startHeight ?? effectiveH
                                    // Modal is horizontally centered, so dragging right edge expands width symmetrically (2x)
                                    let newW = min(maxW, max(560, baseW + value.translation.width * 2))
                                    let newH = min(maxH, max(300, baseH + value.translation.height))
                                    vm.setSearchOverlaySize(width: newW, height: newH)
                                }
                                .onEnded { _ in
                                    resizeState.startWidth = nil
                                    resizeState.startHeight = nil
                                }
                        )
                }
            }
            .padding(16)
            .frame(width: effectiveW, height: effectiveH)
            .liquidGlassRounded(16, interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
            .padding(.top, 48)
            .onAppear {
                inputFocused = true
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}
