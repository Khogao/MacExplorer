import SwiftUI

public struct SearchOverlayView: View {
    @ObservedObject var vm: ExplorerViewModel
    @FocusState private var inputFocused: Bool

    public var body: some View {
        let p = vm.palette
        ZStack(alignment: .top) {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { vm.closeSearchOverlay() }

            VStack(alignment: .leading, spacing: 10) {
                // Header status line
                HStack(spacing: 8) {
                    Text("INSTANT SEARCH")
                        .font(AppFonts.ui(10.5, weight: .bold))
                        .tracking(0.8)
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
                    .frame(width: 280)
                    .labelsHidden()

                    if vm.searchMode == .filename {
                        Text("\(vm.indexedCount.formatted()) indexed")
                            .font(AppFonts.ui(11.5))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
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
                            .fixedSize()
                    }

                    Spacer(minLength: 4)

                    Text("ESC")
                        .font(AppFonts.mono(10))
                        .foregroundStyle(p.textMuted)
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(p.bgCanvas))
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
                            set: { vm.runGlobalSearch($0) }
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
                                    : "Type 2+ characters to search inside text/code/markdown/json/csv/html files in the current folder (skips secrets & build dirs)."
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
                                            Text("L\(hit.lineNumber)")
                                                .font(AppFonts.mono(10.5, weight: .bold))
                                                .foregroundStyle(p.accent)
                                                .frame(width: 42, alignment: .leading)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(hit.relativePath)
                                                    .font(AppFonts.ui(12.5, weight: .semibold))
                                                    .foregroundStyle(p.textPrimary)
                                                    .lineLimit(1)
                                                Text(hit.snippet)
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
                                    HStack(spacing: 10) {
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
                    .frame(height: 330)
                    .onChange(of: vm.searchSelectedIndex) { _, newIdx in
                        proxy.scrollTo(newIdx, anchor: nil)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 740)
            .liquidGlassRounded(16, interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
            .padding(.horizontal, 24)
            .padding(.top, 56)
            .onAppear {
                inputFocused = true
            }
        }
    }
}
