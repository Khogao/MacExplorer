import SwiftUI
import AppKit

// MARK: - 1. Storage Breakdown Modal (⇧⌘S)

@MainActor
public struct StorageBreakdownModalView: View {
    @ObservedObject var vm: ExplorerViewModel

    public init(vm: ExplorerViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        let totalBytes = vm.storageItems.reduce(UInt64(0)) { $0 &+ $1.bytes }
        let maxBytes = max(vm.storageItems.first?.bytes ?? 1, 1)

        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { vm.closeStorageModal() }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "chart.pie.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(p.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Storage Breakdown")
                            .font(AppFonts.ui(15, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        if let dir = vm.storageScanDir {
                            Text(dir.path)
                                .font(AppFonts.mono(10.5))
                                .foregroundStyle(p.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer()

                    if vm.storageScanning {
                        ProgressView().controlSize(.small)
                        Text("Scanning…")
                            .font(AppFonts.ui(11.5))
                            .foregroundStyle(p.textSecondary)
                    } else {
                        Text("Total: \(formatSize(totalBytes))")
                            .font(AppFonts.mono(12, weight: .semibold))
                            .foregroundStyle(p.accent)
                    }

                    Button {
                        if let dir = vm.storageScanDir {
                            vm.openStorageBreakdown(for: dir)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.textSecondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Rescan folder storage")
                    .accessibilityLabel("Rescan folder storage")

                    Button {
                        vm.closeStorageModal()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .padding(5)
                            .background(Circle().fill(p.bgCard))
                    }
                    .buttonStyle(.plain)
                    .help("Close Storage Breakdown (Esc)")
                    .accessibilityLabel("Close Storage Breakdown")
                }

                Divider().overlay(p.border)

                if vm.storageItems.isEmpty && !vm.storageScanning {
                    VStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(p.textMuted)
                        Text("This folder is empty.")
                            .font(AppFonts.ui(13))
                            .foregroundStyle(p.textSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                } else {
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 6) {
                            ForEach(vm.storageItems) { item in
                                let share = totalBytes > 0 ? Double(item.bytes) / Double(totalBytes) : 0
                                let barFrac = Double(item.bytes) / Double(maxBytes)
                                HStack(spacing: 10) {
                                    Image(systemName: item.isDir ? "folder.fill" : "doc.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(item.isDir ? p.folder : p.document)
                                        .frame(width: 18)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(item.name)
                                                .font(AppFonts.ui(12.5, weight: .medium))
                                                .foregroundStyle(p.textPrimary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            if item.isDir {
                                                Text("(\(item.itemCount.formatted()) files)")
                                                    .font(AppFonts.mono(10))
                                                    .foregroundStyle(p.textMuted)
                                                    .lineLimit(1)
                                                    .fixedSize(horizontal: true, vertical: false)
                                            }
                                            Spacer()
                                            Text(formatSize(item.bytes))
                                                .font(AppFonts.mono(11.5, weight: .semibold))
                                                .foregroundStyle(p.textPrimary)
                                                .lineLimit(1)
                                                .fixedSize(horizontal: true, vertical: false)
                                            Text(String(format: "%.1f%%", share * 100))
                                                .font(AppFonts.mono(10.5))
                                                .foregroundStyle(p.textMuted)
                                                .lineLimit(1)
                                                .frame(minWidth: 56, alignment: .trailing)
                                                .fixedSize(horizontal: true, vertical: false)
                                        }

                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(p.bgCard)
                                                Capsule()
                                                    .fill(share > 0.35 ? p.warning : p.accent)
                                                    .frame(width: max(4, geo.size.width * CGFloat(barFrac)))
                                            }
                                        }
                                        .frame(height: 5)
                                    }

                                    HStack(spacing: 4) {
                                        if item.isDir {
                                            Button {
                                                vm.openStorageBreakdown(for: item.url)
                                            } label: {
                                                Image(systemName: "magnifyingglass")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(p.accent)
                                                    .frame(width: 22, height: 22)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .help("Drill into \(item.name)")
                                            .accessibilityLabel("Drill into \(item.name)")
                                        }

                                        Button {
                                            vm.closeStorageModal()
                                            if item.isDir {
                                                vm.navigate(to: item.url)
                                            } else {
                                                vm.navigate(to: item.url.deletingLastPathComponent(), selectAfterLoad: item.url)
                                            }
                                        } label: {
                                            Image(systemName: "arrow.right.circle")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(p.textSecondary)
                                                .frame(width: 22, height: 22)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .help("Open \(item.name) in Explorer")
                                        .accessibilityLabel("Open \(item.name) in Explorer")
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                        .fill(p.bgCard.opacity(0.55))
                                )
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(height: 360)
                }

                HStack {
                    if let dir = vm.storageScanDir, dir.path != "/" {
                        Button {
                            vm.openStorageBreakdown(for: dir.deletingLastPathComponent())
                        } label: {
                            Label("Up One Level", systemImage: "chevron.up")
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                    Button("Done") { vm.closeStorageModal() }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)
                }
            }
            .padding(18)
            .frame(maxWidth: 680)
            .liquidGlassRounded(AppRadius.modal, interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
            .padding(.horizontal, 24)
        }
    }
}

// MARK: - 2. Batch Rename Modal (⇧⌘R)

@MainActor
public struct BatchRenameModalView: View {
    @ObservedObject var vm: ExplorerViewModel

    public init(vm: ExplorerViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        let rows = vm.batchRenamePreviewRows()
        let changedCount = rows.filter(\.isChanged).count
        let hasConflicts = rows.contains(where: \.hasConflict)

        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { vm.batchRenameModalOpen = false }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "pencil.and.list.clipboard")
                        .font(.system(size: 16))
                        .foregroundStyle(p.accent)
                    Text("Batch Rename (\(vm.batchRenameTargets.count) items)")
                        .font(AppFonts.ui(15, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Button {
                        vm.batchRenameModalOpen = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .padding(5)
                            .background(Circle().fill(p.bgCard))
                    }
                    .buttonStyle(.plain)
                    .help("Close Batch Rename (Esc)")
                    .accessibilityLabel("Close Batch Rename")
                }

                // Mode selector
                Picker("Mode", selection: $vm.batchRenameMode) {
                    ForEach(BatchRenameMode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                // Mode-specific controls
                switch vm.batchRenameMode {
                case .findReplace:
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Find").font(AppFonts.ui(11, weight: .semibold)).foregroundStyle(p.textSecondary)
                            TextField("Text to find", text: $vm.batchFindText)
                                .textFieldStyle(.roundedBorder)
                                .font(AppFonts.ui(12.5))
                                .onExitCommand { vm.batchRenameModalOpen = false }
                                .onSubmit { if changedCount > 0 && !hasConflicts { vm.applyBatchRename(rows: rows) } }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Replace With").font(AppFonts.ui(11, weight: .semibold)).foregroundStyle(p.textSecondary)
                            TextField("Replacement", text: $vm.batchReplaceText)
                                .textFieldStyle(.roundedBorder)
                                .font(AppFonts.ui(12.5))
                                .onExitCommand { vm.batchRenameModalOpen = false }
                                .onSubmit { if changedCount > 0 && !hasConflicts { vm.applyBatchRename(rows: rows) } }
                        }
                    }

                case .prefixSuffix:
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Add Prefix").font(AppFonts.ui(11, weight: .semibold)).foregroundStyle(p.textSecondary)
                            TextField("e.g. 2026_", text: $vm.batchPrefixText)
                                .textFieldStyle(.roundedBorder)
                                .font(AppFonts.ui(12.5))
                                .onExitCommand { vm.batchRenameModalOpen = false }
                                .onSubmit { if changedCount > 0 && !hasConflicts { vm.applyBatchRename(rows: rows) } }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Add Suffix (before extension)").font(AppFonts.ui(11, weight: .semibold)).foregroundStyle(p.textSecondary)
                            TextField("e.g. _final", text: $vm.batchSuffixText)
                                .textFieldStyle(.roundedBorder)
                                .font(AppFonts.ui(12.5))
                                .onExitCommand { vm.batchRenameModalOpen = false }
                                .onSubmit { if changedCount > 0 && !hasConflicts { vm.applyBatchRename(rows: rows) } }
                        }
                    }

                case .sequence:
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Base Name (optional)").font(AppFonts.ui(11, weight: .semibold)).foregroundStyle(p.textSecondary)
                            TextField("e.g. Photo", text: $vm.batchBaseName)
                                .textFieldStyle(.roundedBorder)
                                .font(AppFonts.ui(12.5))
                                .onExitCommand { vm.batchRenameModalOpen = false }
                                .onSubmit { if changedCount > 0 && !hasConflicts { vm.applyBatchRename(rows: rows) } }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Start #").font(AppFonts.ui(11, weight: .semibold)).foregroundStyle(p.textSecondary)
                            Stepper("\(vm.batchStartNumber)", value: $vm.batchStartNumber, in: 0...9999)
                                .font(AppFonts.mono(12))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Digits").font(AppFonts.ui(11, weight: .semibold)).foregroundStyle(p.textSecondary)
                            Stepper("\(vm.batchPadDigits)", value: $vm.batchPadDigits, in: 1...5)
                                .font(AppFonts.mono(12))
                        }
                    }

                case .letterCase:
                    Picker("Case Style", selection: $vm.batchCaseStyle) {
                        ForEach(BatchRenameCaseStyle.allCases, id: \.self) { c in
                            Text(c.rawValue).tag(c)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Divider().overlay(p.border)

                // Live diff preview
                ScrollView(.vertical) {
                    LazyVStack(spacing: 4) {
                        ForEach(rows) { row in
                            HStack(spacing: 8) {
                                Text(row.originalName)
                                    .font(AppFonts.mono(11))
                                    .foregroundStyle(p.textMuted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10))
                                    .foregroundStyle(row.hasConflict ? p.danger : (row.isChanged ? p.accent : p.textMuted))

                                Text(row.proposedName)
                                    .font(AppFonts.mono(11, weight: row.isChanged ? .semibold : .regular))
                                    .foregroundStyle(row.hasConflict ? p.danger : (row.isChanged ? p.textPrimary : p.textMuted))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                                    .fill(row.hasConflict ? p.danger.opacity(0.14) : (row.isChanged ? p.bgSelected.opacity(0.6) : p.bgCard.opacity(0.35)))
                            )
                        }
                    }
                }
                .frame(height: 240)

                HStack {
                    if hasConflicts {
                        Label("Duplicate target names detected — adjust pattern", systemImage: "exclamationmark.triangle.fill")
                            .font(AppFonts.ui(11))
                            .foregroundStyle(p.danger)
                    } else {
                        Text("\(changedCount) of \(rows.count) item(s) will be renamed · Undoable via ⌘Z")
                            .font(AppFonts.ui(11))
                            .foregroundStyle(p.textMuted)
                    }
                    Spacer()
                    Button("Cancel") { vm.batchRenameModalOpen = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Rename \(changedCount) Item(s)") {
                        vm.applyBatchRename(rows: rows)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)
                    .disabled(changedCount == 0 || hasConflicts)
                }
            }
            .padding(18)
            .frame(maxWidth: 680)
            .liquidGlassRounded(AppRadius.modal, interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
            .padding(.horizontal, 24)
        }
    }
}

// MARK: - 3. Dual-Pane Secondary Explorer (⌘M)

@MainActor
public struct DualPaneSecondaryView: View {
    @ObservedObject var vm: ExplorerViewModel

    public init(vm: ExplorerViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        VStack(spacing: 0) {
            // Secondary pane header bar
            HStack(spacing: 6) {
                Button {
                    vm.secondaryGoBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(vm.secondaryCanGoBack ? p.textPrimary : p.textMuted.opacity(0.4))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!vm.secondaryCanGoBack)
                .help("Back in right pane")
                .accessibilityLabel("Back in right pane")

                Button {
                    vm.secondaryGoUp()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(vm.secondaryDir.path != "/" ? p.textPrimary : p.textMuted.opacity(0.4))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(vm.secondaryDir.path == "/")
                .help("Up one level in right pane")
                .accessibilityLabel("Up one level in right pane")

                Text(vm.secondaryDir.path == "/" ? "Macintosh HD" : vm.secondaryDir.lastPathComponent)
                    .font(AppFonts.ui(12, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(vm.secondaryDir.path)
                    .accessibilityLabel(vm.secondaryDir.path)

                Spacer(minLength: 4)

                let hasLeftSelection = !(vm.currentTab?.selectedPaths.isEmpty ?? true)
                Button {
                    vm.copySelectedToSecondaryPane()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.right.doc.on.clipboard")
                            .font(.system(size: 10.5))
                        Text("Copy Here")
                            .font(AppFonts.ui(10.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(p.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgSelected))
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasLeftSelection)
                .opacity(hasLeftSelection ? 1.0 : 0.45)
                .help("Copy selected files from left pane into this folder")
                .accessibilityLabel("Copy selected files from left pane here")

                Button {
                    vm.syncSecondaryToPrimary()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.textSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Sync right pane to match left pane folder")
                .accessibilityLabel("Sync right pane folder")

                Button {
                    vm.toggleSplitPane()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(p.textMuted)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Dual-Pane Split View (⌘M)")
                .accessibilityLabel("Close Dual-Pane Split View")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(p.bgToolbar)
            .overlay(alignment: .bottom) {
                Rectangle().fill(p.border).frame(height: 1)
            }

            // Secondary pane file list
            if vm.secondaryLoading && vm.secondaryEntries.isEmpty {
                VStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading…").font(AppFonts.ui(11.5)).foregroundStyle(p.textMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
            } else if vm.secondaryEntries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(p.textMuted)
                    Text("Empty folder — drop files here")
                        .font(AppFonts.ui(12))
                        .foregroundStyle(p.textMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
                .dropDestination(for: URL.self) { urls, _ in
                    vm.dropMove(urls: urls, into: vm.secondaryDir)
                    return true
                }
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 1) {
                        ForEach(vm.secondaryEntries) { entry in
                            let isSelected = vm.secondarySelectedPath == entry.path
                            HStack(spacing: 8) {
                                Image(systemName: entry.kind.sfSymbol)
                                    .font(.system(size: 13))
                                    .foregroundStyle(p.color(for: entry.kind))
                                    .frame(width: 18)
                                Text(entry.name)
                                    .font(AppFonts.ui(12.5, weight: isSelected ? .medium : .regular))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(entry.isDir ? "Folder" : formatSize(entry.size))
                                    .font(AppFonts.mono(10.5))
                                    .foregroundStyle(p.textMuted)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                    .fill(isSelected ? p.bgSelected : Color.clear)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                if entry.isDir {
                                    vm.navigateSecondary(to: entry.path)
                                } else {
                                    MacSystemActions.openDefault(entry.path)
                                }
                            }
                            .onTapGesture(count: 1) {
                                vm.secondarySelectedPath = entry.path
                                if !entry.isDir {
                                    vm.requestPreview(for: entry.path)
                                }
                            }
                            .draggable(entry.path)
                            .dropDestination(for: URL.self) { urls, _ in
                                guard entry.isDir else { return false }
                                vm.dropMove(urls: urls, into: entry.path)
                                return true
                            }
                            .contextMenu {
                                Button {
                                    if entry.isDir { vm.navigateSecondary(to: entry.path) } else { MacSystemActions.openDefault(entry.path) }
                                } label: {
                                    Label("Open", systemImage: entry.isDir ? "folder" : "arrow.up.forward.app")
                                }
                                Button { vm.openNewTab(dir: entry.isDir ? entry.path : entry.path.deletingLastPathComponent()) } label: {
                                    Label("Open in Left Pane Tab", systemImage: "arrow.left.square")
                                }
                                Divider()
                                Button { vm.copySelection(paths: [entry.path]) } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                }
                                Button { vm.copyPath(entry.path) } label: {
                                    Label("Copy as Path", systemImage: "link")
                                }
                                Divider()
                                Button(role: .destructive) { vm.trashSelection(paths: [entry.path]) } label: {
                                    Label("Move to Trash", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(6)
                }
                .background(p.bgCanvas)
                .dropDestination(for: URL.self) { urls, _ in
                    vm.dropMove(urls: urls, into: vm.secondaryDir)
                    return true
                }
            }
        }
    }
}
