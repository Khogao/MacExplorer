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
                        HStack(spacing: 6) {
                            Text("Storage & Duplicates")
                                .font(AppFonts.ui(15, weight: .bold))
                                .foregroundStyle(p.textPrimary)
                            Text("Rust Core")
                                .font(AppFonts.mono(9.5, weight: .bold))
                                .foregroundStyle(p.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(p.bgSelected))
                        }
                        if let dir = vm.storageScanDir {
                            Text(dir.path)
                                .font(AppFonts.mono(10.5))
                                .foregroundStyle(p.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer()

                    Button {
                        if vm.storageShowDuplicatesTab {
                            vm.scanDuplicatesInStorageDir()
                        } else if let dir = vm.storageScanDir {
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
                    .help("Rescan folder")
                    .accessibilityLabel("Rescan folder")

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

                // Segmented mode switcher + live size/waste summary on dedicated row (no overflow at +4pt)
                HStack(spacing: 10) {
                    HStack(spacing: 2) {
                        Button {
                            vm.storageShowDuplicatesTab = false
                        } label: {
                            Text("Storage")
                                .font(AppFonts.ui(11, weight: !vm.storageShowDuplicatesTab ? .semibold : .medium))
                                .foregroundStyle(!vm.storageShowDuplicatesTab ? p.accent : p.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(!vm.storageShowDuplicatesTab ? p.bgSelected : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            vm.storageShowDuplicatesTab = true
                            if vm.duplicateGroups.isEmpty && !vm.duplicatesScanning {
                                vm.scanDuplicatesInStorageDir()
                            }
                        } label: {
                            Text("Duplicates (BLAKE3)")
                                .font(AppFonts.ui(11, weight: vm.storageShowDuplicatesTab ? .semibold : .medium))
                                .foregroundStyle(vm.storageShowDuplicatesTab ? p.accent : p.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(vm.storageShowDuplicatesTab ? p.bgSelected : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(2)
                    .background(Capsule().fill(p.bgCard))

                    Spacer()

                    if !vm.storageShowDuplicatesTab {
                        if vm.storageScanning {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(formatSize(totalBytes))
                                .font(AppFonts.mono(11.5, weight: .semibold))
                                .foregroundStyle(p.accent)
                        }
                    } else {
                        if vm.duplicatesScanning {
                            ProgressView().controlSize(.small)
                        } else {
                            let wasted = vm.duplicateGroups.reduce(UInt64(0)) { $0 &+ $1.wasted_bytes }
                            Text(wasted > 0 ? "Waste: \(formatSize(wasted))" : "0 dupes")
                                .font(AppFonts.mono(11.5, weight: .semibold))
                                .foregroundStyle(wasted > 0 ? p.warning : p.success)
                        }
                    }
                }

                Divider().overlay(p.border)

                if vm.storageShowDuplicatesTab {
                    if vm.duplicatesScanning {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.regular)
                            Text("Hashing candidates with 3-stage Rust BLAKE3…")
                                .font(AppFonts.ui(12.5))
                                .foregroundStyle(p.textSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 280)
                    } else if vm.duplicateGroups.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(p.success)
                            Text("No duplicate files (≥ 1 KB) found.")
                                .font(AppFonts.ui(13, weight: .medium))
                                .foregroundStyle(p.textSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 280)
                    } else {
                        ScrollView(.vertical) {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                ForEach(vm.duplicateGroups) { group in
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text("\(group.paths.count) identical copies · \(formatSize(group.file_size)) each")
                                                .font(AppFonts.ui(12, weight: .semibold))
                                                .foregroundStyle(p.textPrimary)
                                            Spacer()
                                            Text("Reclaimable: \(formatSize(group.wasted_bytes))")
                                                .font(AppFonts.mono(10.5, weight: .semibold))
                                                .foregroundStyle(p.warning)
                                        }
                                        ForEach(Array(group.paths.enumerated()), id: \.offset) { idx, pathStr in
                                            let url = URL(fileURLWithPath: pathStr)
                                            HStack(spacing: 8) {
                                                Text(idx == 0 ? "KEEP" : "DUP ")
                                                    .font(AppFonts.mono(9.5, weight: .bold))
                                                    .foregroundStyle(idx == 0 ? p.success : p.warning)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(RoundedRectangle(cornerRadius: 4).fill((idx == 0 ? p.success : p.warning).opacity(0.15)))
                                                Text(url.lastPathComponent)
                                                    .font(AppFonts.ui(12, weight: .medium))
                                                    .foregroundStyle(p.textPrimary)
                                                    .lineLimit(1)
                                                Text(url.deletingLastPathComponent().path)
                                                    .font(AppFonts.mono(10))
                                                    .foregroundStyle(p.textMuted)
                                                    .lineLimit(1)
                                                    .truncationMode(.head)
                                                Spacer()
                                                Button {
                                                    MacSystemActions.revealInFinder([url])
                                                } label: {
                                                    Image(systemName: "magnifyingglass")
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(p.textSecondary)
                                                        .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)
                                                .help("Reveal \(url.lastPathComponent) in Finder")
                                                .accessibilityLabel("Reveal \(url.lastPathComponent) in Finder")

                                                if idx > 0 {
                                                    Button {
                                                        vm.trashDuplicateFile(url)
                                                    } label: {
                                                        Image(systemName: "trash")
                                                            .font(.system(size: 11))
                                                            .foregroundStyle(p.danger)
                                                            .contentShape(Rectangle())
                                                    }
                                                    .buttonStyle(.plain)
                                                    .help("Move duplicate \(url.lastPathComponent) to Trash")
                                                    .accessibilityLabel("Move duplicate \(url.lastPathComponent) to Trash")
                                                }
                                            }
                                        }
                                    }
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCard.opacity(0.6)))
                                    .overlay(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).stroke(p.border.opacity(0.7), lineWidth: 1))
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .frame(maxHeight: 380)
                    }
                } else if vm.storageItems.isEmpty && !vm.storageScanning {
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
                    .frame(maxHeight: 360)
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
                    .accessibilityLabel("Letter Case Style")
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

                Button {
                    vm.toggleDualPaneDiff()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.left.arrow.right.square")
                            .font(.system(size: 10.5))
                        Text("Diff")
                            .font(AppFonts.ui(10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(vm.showDualPaneDiff ? Color.white : p.textPrimary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                            .fill(vm.showDualPaneDiff ? p.accent : p.bgSelected)
                    )
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Compare left and right folders side-by-side")
                .accessibilityLabel("Toggle Folder Diff")

                let hasLeftSelection = !(vm.currentTab?.selectedPaths.isEmpty ?? true)
                Button {
                    vm.copySelectedToSecondaryPane()
                } label: {
                    Image(systemName: "arrow.right.doc.on.clipboard")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(p.accent)
                        .frame(width: 24, height: 22)
                        .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgSelected))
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

            let diffSummary = vm.dualPaneDiffSummary
            if let diff = diffSummary {
                dualPaneDiffBar(diff: diff, palette: p)
            }

            let displayedEntries: [FileEntry] = {
                guard let diff = diffSummary, vm.dualPaneDiffOnlyChanges else {
                    return vm.secondaryEntries
                }
                return vm.secondaryEntries.filter { diff.rightStatuses[$0.path] != .identical }
            }()

            // Secondary pane file list
            if vm.secondaryLoading && vm.secondaryEntries.isEmpty {
                VStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading…").font(AppFonts.ui(11.5)).foregroundStyle(p.textMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.bgCanvas)
            } else if displayedEntries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: vm.dualPaneDiffOnlyChanges ? "checkmark.circle" : "folder")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(p.textMuted)
                    Text(vm.dualPaneDiffOnlyChanges ? "No differences in right pane" : "Empty folder — drop files here")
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
                        ForEach(displayedEntries) { entry in
                            let isSelected = vm.secondarySelectedPath == entry.path
                            let rowDiff = diffSummary?.rightStatuses[entry.path]
                            HStack(spacing: 8) {
                                EntryIconView(entry: entry, iconSize: 16, symbolSize: 13, frameWidth: 18, palette: p)
                                Text(entry.name)
                                    .font(AppFonts.ui(12.5, weight: isSelected ? .medium : .regular))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                if let rowDiff, rowDiff != .identical {
                                    DualPaneDiffBadge(status: rowDiff, isLeftPane: false, palette: p)
                                }
                                Text(entry.isDir ? "Folder" : formatSize(entry.size))
                                    .font(AppFonts.mono(10.5))
                                    .foregroundStyle(p.textMuted)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .opacity(rowDiff == .identical && !entry.isDir ? 0.5 : 1.0)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                    .fill(isSelected ? p.bgSelected : diffRowTint(rowDiff, palette: p))
                            )
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                vm.setActivePane(.secondary)
                                if entry.isDir {
                                    vm.navigateSecondary(to: entry.path)
                                } else {
                                    MacSystemActions.openDefault(entry.path)
                                }
                            }
                            .onTapGesture(count: 1) {
                                vm.setActivePane(.secondary)
                                vm.secondarySelectedPath = entry.path
                                vm.requestPreview(for: entry.path)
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

    @ViewBuilder
    private func dualPaneDiffBar(diff: PowerToolsEngine.FolderDiffSummary, palette p: Palette) -> some View {
        let canPushRight = diff.leftOnlyCount > 0
        let canPullLeft = diff.rightOnlyCount > 0

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("L only: \(diff.leftOnlyCount)")
                    .font(AppFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(p.success)
                Text("R only: \(diff.rightOnlyCount)")
                    .font(AppFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(p.accent)
                Text("Diff: \(diff.changedCount)")
                    .font(AppFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(p.warning)
                Text("Same: \(diff.identicalCount)")
                    .font(AppFonts.mono(10.5))
                    .foregroundStyle(p.textMuted)
                Spacer(minLength: 4)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button {
                        vm.dualPaneDiffOnlyChanges.toggle()
                    } label: {
                        Text(vm.dualPaneDiffOnlyChanges ? "Diffs Only" : "Show All")
                            .font(AppFonts.ui(10.5, weight: .medium))
                            .foregroundStyle(vm.dualPaneDiffOnlyChanges ? Color.white : p.textPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                                    .fill(vm.dualPaneDiffOnlyChanges ? p.accent : p.bgCard)
                            )
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .help("Hide identical items in the right pane")
                    .accessibilityLabel("Toggle show differences only")

                    Button {
                        vm.syncMissingToRightPane()
                    } label: {
                        Text("Copy Missing →")
                            .font(AppFonts.ui(10.5, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgSelected))
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .disabled(!canPushRight)
                    .opacity(canPushRight ? 1.0 : 0.45)
                    .help("Copy items that exist only in the left folder into this folder")
                    .accessibilityLabel("Copy missing items to right pane")

                    Button {
                        vm.syncMissingToLeftPane()
                    } label: {
                        Text("← Copy Missing")
                            .font(AppFonts.ui(10.5, weight: .semibold))
                            .foregroundStyle(p.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgSelected))
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .disabled(!canPullLeft)
                    .opacity(canPullLeft ? 1.0 : 0.45)
                    .help("Copy items that exist only in this folder into the left folder")
                    .accessibilityLabel("Copy missing items to left pane")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(p.bgCard.opacity(0.65))
        .overlay(alignment: .bottom) {
            Rectangle().fill(p.border).frame(height: 1)
        }
    }

    private func diffRowTint(_ status: PowerToolsEngine.FolderDiffStatus?, palette p: Palette) -> Color {
        guard let status else { return .clear }
        switch status {
        case .rightOnly: return p.accent.opacity(0.08)
        case .newerRight, .newerLeft, .sizeDiff: return p.warning.opacity(0.09)
        case .leftOnly, .identical: return .clear
        }
    }
}

@MainActor
public struct DualPaneDiffBadge: View {
    let status: PowerToolsEngine.FolderDiffStatus
    let isLeftPane: Bool
    let palette: Palette

    /// Badge text and colour for this pane, or nil when the item gets no badge here
    /// (identical items, and the older copy of a "Newer" pair).
    nonisolated public static func label(for status: PowerToolsEngine.FolderDiffStatus, isLeftPane: Bool) -> String? {
        switch status {
        case .leftOnly: return isLeftPane ? "Only Here" : nil
        case .rightOnly: return isLeftPane ? nil : "Only Here"
        case .newerLeft: return isLeftPane ? "Newer" : nil
        case .newerRight: return isLeftPane ? nil : "Newer"
        case .sizeDiff: return "Different Size"
        case .identical: return nil
        }
    }

    public var body: some View {
        if let label = Self.label(for: status, isLeftPane: isLeftPane) {
            let tint: Color = {
                switch status {
                case .leftOnly, .rightOnly: return palette.accent
                case .newerLeft, .newerRight: return palette.success
                default: return palette.warning
                }
            }()
            Text(label)
                .font(AppFonts.mono(9.5, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(tint.opacity(0.14))
                )
                .fixedSize()
                .accessibilityLabel("Folder Diff: \(label)")
        }
    }
}
