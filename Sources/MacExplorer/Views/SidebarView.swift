import SwiftUI

public struct SidebarView: View {
    @ObservedObject var vm: ExplorerViewModel

    public var body: some View {
        let p = vm.palette
        let currentDir = vm.currentTab?.currentDir
        let inPhotosLibrary = vm.currentTab?.isPhotosLibrary == true
        let matchedNASDriveRoots: Set<URL> = Set(
            vm.networkLocations.compactMap { vm.mountedDrive(for: $0)?.root.standardizedFileURL }
        )
        let inSavedNAS = !inPhotosLibrary && vm.activeTagView == nil && currentDir != nil && vm.networkLocations.contains { loc in
            if let drive = vm.mountedDrive(for: loc), let dir = currentDir {
                return NetworkLocationMatcher.isPath(dir, insideVolume: drive.root)
            }
            return false
        }
        let matchedShortcut = !inPhotosLibrary && vm.activeTagView == nil && currentDir != nil && (
            vm.quickAccess.contains { $0.path.standardizedFileURL == currentDir }
            || vm.pinnedFolders.contains { $0.standardizedFileURL == currentDir }
            || vm.drives.contains { $0.root == currentDir }
            || vm.cloudDrives.contains { $0.path.standardizedFileURL == currentDir }
            || inSavedNAS
        )

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // Quick Access / Favorites
                VStack(alignment: .leading, spacing: 2) {
                    sectionHeader("FAVORITES", palette: p)
                    ForEach(vm.quickAccess) { item in
                        sidebarRow(
                            icon: item.sfSymbol,
                            iconColor: p.accent,
                            title: item.label,
                            isActive: !inPhotosLibrary && vm.activeTagView == nil && currentDir == item.path.standardizedFileURL,
                            palette: p
                        ) {
                            vm.navigate(to: item.path)
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            vm.dropMove(urls: urls, into: item.path)
                            return true
                        }
                        .contextMenu {
                            favoriteContextMenu(url: item.path, label: item.label, isPinnedItem: false)
                        }
                    }

                    sidebarRow(
                        icon: "photo.on.rectangle.angled",
                        iconColor: p.image,
                        title: "Photos Library",
                        isActive: inPhotosLibrary,
                        palette: p
                    ) {
                        vm.openPhotosLibrary()
                    }
                    .contextMenu {
                        Button { vm.openPhotosLibrary() } label: {
                            Label("Open Photos Library", systemImage: "photo.on.rectangle.angled")
                        }
                        Button {
                            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Photos.app"))
                        } label: {
                            Label("Open in Apple Photos", systemImage: "arrow.up.forward.app")
                        }
                        Divider()
                        Button {
                            let libURL = FileManager.default.homeDirectoryForCurrentUser
                                .appendingPathComponent("Pictures/Photos Library.photoslibrary")
                            MacSystemActions.revealInFinder([libURL])
                        } label: {
                            Label("Reveal Library in Finder", systemImage: "magnifyingglass")
                        }
                        Button { vm.reloadPhotosLibrary() } label: {
                            Label("Refresh Photos Library", systemImage: "arrow.clockwise")
                        }
                    }

                    ForEach(vm.pinnedFolders, id: \.self) { pinnedURL in
                        sidebarRow(
                            icon: "pin.fill",
                            iconColor: p.folder,
                            title: pinnedURL.lastPathComponent,
                            isActive: !inPhotosLibrary && vm.activeTagView == nil && currentDir == pinnedURL.standardizedFileURL,
                            palette: p
                        ) {
                            vm.navigate(to: pinnedURL)
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            vm.dropMove(urls: urls, into: pinnedURL)
                            return true
                        }
                        .contextMenu {
                            favoriteContextMenu(url: pinnedURL, label: pinnedURL.lastPathComponent, isPinnedItem: true)
                        }
                    }
                }

                // Windows Explorer-style Navigation Folder Tree
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Button {
                            vm.toggleFolderTreeSection()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: vm.showFolderTree ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(p.textMuted)
                                    .frame(width: 10)
                                Text("FOLDER TREE")
                                    .font(AppFonts.ui(10, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(p.textMuted)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(vm.showFolderTree ? "Collapse Folder Tree" : "Expand Folder Tree")
                        .accessibilityLabel(vm.showFolderTree ? "Collapse Folder Tree" : "Expand Folder Tree")

                        Spacer()

                        if vm.showFolderTree {
                            Button {
                                vm.collapseTreeToCurrentDir()
                            } label: {
                                Image(systemName: "scope")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(p.textMuted)
                                    .padding(3)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Focus tree on current folder")
                            .accessibilityLabel("Focus folder tree on current folder")
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 2)

                    if vm.showFolderTree {
                        let nodes = vm.visibleFolderTreeNodes()
                        let activeTreeID = currentDir?.standardizedFileURL.path ?? ""
                        ScrollViewReader { treeProxy in
                            ScrollView(.vertical, showsIndicators: true) {
                                LazyVStack(alignment: .leading, spacing: 1) {
                                    ForEach(nodes) { node in
                                        folderTreeRow(
                                            node: node,
                                            suppressPrimaryHighlight: inPhotosLibrary || vm.activeTagView != nil || matchedShortcut,
                                            palette: p
                                        )
                                        .id(node.id)
                                    }
                                }
                            }
                            .frame(height: vm.folderTreeHeight)
                            .onAppear {
                                guard !activeTreeID.isEmpty else { return }
                                DispatchQueue.main.async {
                                    treeProxy.scrollTo(activeTreeID, anchor: .center)
                                }
                            }
                            .onChange(of: activeTreeID) { _, newID in
                                guard !newID.isEmpty else { return }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        treeProxy.scrollTo(newID, anchor: .center)
                                    }
                                }
                            }
                            .onChange(of: nodes.count) { _, _ in
                                guard !activeTreeID.isEmpty else { return }
                                DispatchQueue.main.async {
                                    treeProxy.scrollTo(activeTreeID, anchor: .center)
                                }
                            }
                        }

                        FolderTreeResizeHandle(
                            currentHeight: vm.folderTreeHeight,
                            palette: p,
                            onResize: { newH in
                                vm.setFolderTreeHeight(newH)
                            },
                            onReset: {
                                vm.resetFolderTreeHeight()
                            }
                        )
                    }
                }

                // Finder Color Tags (collapsible to save space for Folder Tree & Volumes)
                VStack(alignment: .leading, spacing: 2) {
                    let _ = vm.tagVersion
                    Button {
                        vm.toggleTagsSection()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: vm.showTagsSection ? "chevron.down" : "chevron.right")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(p.textMuted)
                                .frame(width: 10)
                            Text("TAGS")
                                .font(AppFonts.ui(10, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(p.textMuted)
                            Spacer()
                            if !vm.showTagsSection {
                                HStack(spacing: 3) {
                                    ForEach(FinderTag.allCases, id: \.self) { tag in
                                        Circle()
                                            .fill(tag.color)
                                            .frame(width: 6, height: 6)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(vm.showTagsSection ? "Collapse Tags" : "Expand Color Tags")
                    .accessibilityLabel(vm.showTagsSection ? "Collapse Color Tags" : "Expand Color Tags")

                    if vm.showTagsSection {
                        ForEach(FinderTag.allCases, id: \.self) { tag in
                            let count = vm.userStore.count(for: tag)
                            Button {
                                vm.openTagView(tag)
                            } label: {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(tag.color)
                                        .frame(width: 9, height: 9)
                                    Text(tag.label)
                                        .font(AppFonts.ui(12.5, weight: vm.activeTagView == tag ? .semibold : .regular))
                                        .foregroundStyle(p.textPrimary)
                                    Spacer()
                                    if count > 0 {
                                        Text("\(count)")
                                            .font(AppFonts.mono(10.5))
                                            .foregroundStyle(p.textMuted)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                        .fill(vm.activeTagView == tag ? p.bgSelected : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Mounted Volumes / Drives
                VStack(alignment: .leading, spacing: 4) {
                    sectionHeader("VOLUMES", palette: p)
                    ForEach(vm.drives) { drive in
                        let suppressesNASHighlight = drive.isNetwork && matchedNASDriveRoots.contains(drive.root.standardizedFileURL)
                        let isActive = vm.activeTagView == nil && !suppressesNASHighlight && currentDir == drive.root
                        HStack(alignment: .top, spacing: 4) {
                            Button {
                                vm.navigate(to: drive.root)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Image(systemName: drive.isNetwork ? "externaldrive.connected.to.line.below" : (drive.isRemovable ? "externaldrive" : "internaldrive"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(drive.isNetwork ? p.markdown : p.textSecondary)
                                        Text(drive.name)
                                            .font(AppFonts.ui(12.5, weight: isActive ? .semibold : .medium))
                                            .foregroundStyle(p.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(drive.badgeLabel)
                                            .font(AppFonts.mono(9.5, weight: .semibold))
                                            .foregroundStyle(drive.isNTFS ? (drive.isReadOnly ? p.warning : p.success) : p.textMuted)
                                            .fixedSize()
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(
                                                RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                                                    .fill(p.bgCard)
                                            )
                                    }

                                    if drive.totalBytes > 0 {
                                        ProgressView(value: min(max(drive.usedFraction, 0), 1))
                                            .progressViewStyle(.linear)
                                            .tint(drive.usedFraction > 0.88 ? p.danger : p.accent)
                                            .controlSize(.mini)
                                            .allowsHitTesting(false)

                                        Text("\(formatSize(drive.freeBytes)) free of \(formatSize(drive.totalBytes))")
                                            .font(AppFonts.mono(10))
                                            .foregroundStyle(p.textMuted)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if drive.root.path != "/" {
                                Button {
                                    vm.ejectDrive(drive)
                                } label: {
                                    Image(systemName: "eject.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(p.textSecondary)
                                        .frame(width: 20, height: 18)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Safe Eject \(drive.name)")
                                .accessibilityLabel("Safe Eject \(drive.name)")
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                .fill(isActive ? p.bgSelected : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .dropDestination(for: URL.self) { urls, _ in
                            guard !drive.isReadOnly else { return false }
                            vm.dropMove(urls: urls, into: drive.root)
                            return true
                        }
                        .contextMenu {
                            Button { vm.navigate(to: drive.root) } label: {
                                Label("Open", systemImage: "folder")
                            }
                            Button { vm.openNewTab(dir: drive.root) } label: {
                                Label("Open in New Tab", systemImage: "plus.rectangle.on.folder")
                            }
                            Divider()
                            Button { vm.openTerminalHere(dir: drive.root) } label: {
                                Label("Open in Terminal", systemImage: "terminal")
                            }
                            Button { MacSystemActions.revealInFinder([drive.root]) } label: {
                                Label("Reveal in Finder", systemImage: "magnifyingglass")
                            }
                            Button { vm.copyPath(drive.root) } label: {
                                Label("Copy as Path", systemImage: "link")
                            }
                            if vm.clipboard != nil && !drive.isReadOnly {
                                Divider()
                                Button { vm.pasteInto(drive.root) } label: {
                                    Label("Paste into \(drive.name)", systemImage: "doc.on.clipboard")
                                }
                            }
                            if drive.isNTFS && drive.isReadOnly {
                                Divider()
                                Button { vm.requestEnableNTFSReadWrite(for: drive) } label: {
                                    Label("Enable NTFS Read-Write…", systemImage: "lock.open")
                                }
                            }
                            if drive.root.path != "/" {
                                Divider()
                                Button { vm.ejectDrive(drive) } label: {
                                    Label("Eject \"\(drive.name)\"", systemImage: "eject")
                                }
                            }
                            Divider()
                            Button { vm.showProperties(for: drive.root) } label: {
                                Label("Get Info / Properties", systemImage: "info.circle")
                            }
                        }
                    }

                    ForEach(vm.linuxPartitions) { part in
                        Button {
                            vm.requestMountLinuxPartition(part)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "externaldrive.badge.plus")
                                    .font(.system(size: 12))
                                    .foregroundStyle(p.code)
                                Text(part.name)
                                    .font(AppFonts.ui(12, weight: .medium))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text("Linux")
                                    .font(AppFonts.mono(9.5, weight: .semibold))
                                    .foregroundStyle(p.code)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous).fill(p.bgCard))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .help("Mount \(part.deviceNode) (\(part.sizeLabel)) via anylinuxfs — asks before running")
                        .accessibilityLabel("Mount Linux partition \(part.name)")
                    }
                }

                // Auto-detected Cloud Storage (iCloud Drive, Google Drive, OneDrive, Dropbox)
                if !vm.cloudDrives.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        sectionHeader("CLOUD", palette: p)
                        ForEach(vm.cloudDrives) { cloud in
                            sidebarRow(
                                icon: cloud.sfSymbol,
                                iconColor: p.accent,
                                title: cloud.label,
                                isActive: !inPhotosLibrary && vm.activeTagView == nil && currentDir == cloud.path.standardizedFileURL,
                                palette: p
                            ) {
                                vm.navigate(to: cloud.path)
                            }
                            .dropDestination(for: URL.self) { urls, _ in
                                vm.dropMove(urls: urls, into: cloud.path)
                                return true
                            }
                            .contextMenu {
                                favoriteContextMenu(url: cloud.path, label: cloud.label, isPinnedItem: false)
                            }
                        }
                    }
                }

                // Network / NAS (SMB / NFS / WebDAV)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        sectionHeader("NETWORK / NAS", palette: p)
                        Spacer()
                        Button {
                            vm.refreshLANDiscovery()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(p.textMuted)
                                .padding(4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Scan LAN for Network Servers")
                        .accessibilityLabel("Scan LAN for Network Servers")

                        Button {
                            vm.openConnectNASModal()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(p.accent)
                                .padding(4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Connect to Network / NAS Server")
                        .accessibilityLabel("Connect to Network or NAS Server")
                    }

                    if vm.networkLocations.isEmpty {
                        Text("Click + to add SMB, NFS, or WebDAV")
                            .font(AppFonts.ui(11))
                            .foregroundStyle(p.textMuted)
                            .padding(.horizontal, 8)
                    } else {
                        ForEach(vm.networkLocations) { loc in
                            let mounted = vm.mountedDrive(for: loc)
                            let isMounted = mounted != nil
                            let isConnecting = vm.connectingLocationIDs.contains(loc.id)
                            let isActive = !inPhotosLibrary && vm.activeTagView == nil && (
                                mounted.flatMap { drv in
                                    currentDir.map { NetworkLocationMatcher.isPath($0, insideVolume: drv.root) }
                                } ?? false
                            )
                            HStack(spacing: 4) {
                                Button {
                                    vm.connectOrOpenSavedNAS(loc)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: loc.protocolKind.sfSymbol)
                                            .font(.system(size: 12))
                                            .foregroundStyle(isMounted ? p.markdown : p.textSecondary)
                                            .frame(width: 16)

                                        if isConnecting {
                                            ProgressView()
                                                .controlSize(.mini)
                                        } else if isMounted {
                                            Circle()
                                                .fill(p.success)
                                                .frame(width: 6, height: 6)
                                                .accessibilityLabel("Connected")
                                        }

                                        Text(loc.label)
                                            .font(AppFonts.ui(12.5, weight: isActive ? .semibold : .regular))
                                            .foregroundStyle(p.textPrimary)
                                            .lineLimit(1)

                                        Spacer(minLength: 4)

                                        Text(loc.protocolKind.displayName)
                                            .font(AppFonts.mono(9.5, weight: .semibold))
                                            .foregroundStyle(p.textMuted)
                                            .lineLimit(1)
                                            .fixedSize()
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(
                                                RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                                                    .fill(p.bgCard)
                                            )
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if isMounted {
                                    Button {
                                        vm.disconnectNetworkLocation(loc)
                                    } label: {
                                        Image(systemName: "eject.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(p.textSecondary)
                                            .frame(width: 20, height: 18)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Disconnect \(loc.label)")
                                    .accessibilityLabel("Disconnect \(loc.label)")
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                    .fill(isActive ? p.bgSelected : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                    .stroke(isActive ? p.accent.opacity(0.6) : Color.clear, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                            .contextMenu {
                                Button {
                                    vm.connectOrOpenSavedNAS(loc)
                                } label: {
                                    Label(isMounted ? "Open" : "Connect", systemImage: isMounted ? "folder" : "bolt.horizontal")
                                }
                                if isMounted {
                                    Button {
                                        vm.connectOrOpenSavedNAS(loc, openInNewTab: true)
                                    } label: {
                                        Label("Open in New Tab", systemImage: "plus.rectangle.on.folder")
                                    }
                                    Button {
                                        vm.disconnectNetworkLocation(loc)
                                    } label: {
                                        Label("Disconnect", systemImage: "eject")
                                    }
                                }
                                Divider()
                                Button {
                                    vm.openEditNASModal(loc)
                                } label: {
                                    Label("Edit…", systemImage: "pencil")
                                }
                                Button {
                                    vm.copyNetworkAddress(loc.address)
                                } label: {
                                    Label("Copy Address", systemImage: "link")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    vm.removeNetworkLocation(loc)
                                } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                    }

                    // Discovered on LAN subsection
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("DISCOVERED ON LAN")
                                .font(AppFonts.ui(9.5, weight: .semibold))
                                .tracking(0.6)
                                .foregroundStyle(p.textMuted)
                            if vm.isScanningLAN {
                                ProgressView()
                                    .controlSize(.mini)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 4)

                        if vm.discoveredHosts.isEmpty {
                            Text(vm.isScanningLAN ? "Scanning LAN…" : "No LAN servers found")
                                .font(AppFonts.ui(11))
                                .foregroundStyle(p.textMuted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                        } else {
                            ForEach(vm.discoveredHosts) { host in
                                Button {
                                    vm.openAddNASModal(prefillFrom: host)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: host.protocolKind.sfSymbol)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(p.accent)
                                            .frame(width: 16)
                                        Text(host.name)
                                            .font(AppFonts.ui(12, weight: .regular))
                                            .foregroundStyle(p.textPrimary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text(host.protocolKind.displayName)
                                            .font(AppFonts.mono(9.5, weight: .semibold))
                                            .foregroundStyle(p.textMuted)
                                            .lineLimit(1)
                                            .fixedSize()
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(
                                                RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                                                    .fill(p.bgCard)
                                            )
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Connect to \(host.name) (\(host.protocolKind.displayName))")
                                .accessibilityLabel("Connect to \(host.name) via \(host.protocolKind.displayName)")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
        .background(SidebarVibrancyBackground())
        .onAppear {
            vm.startLANDiscovery()
        }
        .onDisappear {
            vm.stopLANDiscovery()
        }
    }

    private func folderTreeRow(
        node: ExplorerViewModel.FolderTreeNode,
        suppressPrimaryHighlight: Bool,
        palette p: Palette
    ) -> some View {
        let indent = CGFloat(min(node.depth, 6)) * 10
        let primarySelected = node.isCurrent && !suppressPrimaryHighlight
        let secondarySelected = node.isCurrent && suppressPrimaryHighlight
        return HStack(spacing: 3) {
            Button {
                vm.toggleTreeExpanded(node.url)
            } label: {
                Image(systemName: node.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(primarySelected ? p.accent : p.textMuted)
                    .frame(width: 14, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(node.isExpanded ? "Collapse \(node.name)" : "Expand \(node.name)")
            .accessibilityLabel(node.isExpanded ? "Collapse \(node.name)" : "Expand \(node.name)")

            Button {
                vm.navigateFromFolderTree(to: node.url)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: node.icon)
                        .font(.system(size: 11.5))
                        .foregroundStyle(primarySelected ? p.accent : (node.isRoot ? p.textSecondary : p.folder))
                        .frame(width: 14)
                    Text(node.name)
                        .font(AppFonts.ui(12, weight: node.isCurrent ? .semibold : (node.isAncestor ? .medium : .regular)))
                        .foregroundStyle(node.isCurrent ? p.textPrimary : (node.isAncestor ? p.textPrimary : p.textSecondary))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 2)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(node.name)
            .accessibilityLabel(node.name)
        }
        .padding(.leading, 6 + indent)
        .padding(.trailing, 6)
        .background(
            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                .fill(primarySelected ? p.bgSelected : (secondarySelected ? p.bgHover.opacity(0.65) : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                .stroke(
                    primarySelected ? p.accent.opacity(vm.folderTreeFocused ? 0.9 : 0.55) : Color.clear,
                    lineWidth: (primarySelected && vm.folderTreeFocused) ? 1.5 : 1
                )
        )
        .dropDestination(for: URL.self) { urls, _ in
            vm.dropMove(urls: urls, into: node.url)
            return true
        }
        .contextMenu {
            let currentTag = vm.tag(for: node.url)
            Button { vm.navigateFromFolderTree(to: node.url) } label: {
                Label("Open", systemImage: "folder")
            }
            Button { vm.openNewTab(dir: node.url) } label: {
                Label("Open in New Tab", systemImage: "plus.rectangle.on.folder")
            }
            Button { vm.toggleTreeExpanded(node.url) } label: {
                Label(node.isExpanded ? "Collapse Folder" : "Expand Folder", systemImage: node.isExpanded ? "chevron.up" : "chevron.down")
            }
            Divider()
            Button { vm.togglePin(node.url) } label: {
                Label(
                    vm.isPinned(node.url) ? "Unpin from Quick Access" : "Pin to Quick Access",
                    systemImage: vm.isPinned(node.url) ? "pin.slash" : "pin"
                )
            }
            Button { vm.openTerminalHere(dir: node.url) } label: {
                Label("Open in Terminal", systemImage: "terminal")
            }
            Button { MacSystemActions.revealInFinder([node.url]) } label: {
                Label("Reveal in Finder", systemImage: "magnifyingglass")
            }
            Divider()
            Button { vm.copySelection(paths: [node.url]) } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            Button { vm.copyPath(node.url) } label: {
                Label("Copy as Path", systemImage: "link")
            }
            Button { vm.compressItems([node.url]) } label: {
                Label("Compress \"\(node.name)\"", systemImage: "doc.zipper")
            }
            Button { vm.duplicateItems([node.url]) } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Divider()
            Menu {
                ForEach(FinderTag.allCases, id: \.self) { tag in
                    Button {
                        vm.setTag(tag, for: [node.url])
                    } label: {
                        Label {
                            Text(tag.label)
                        } icon: {
                            Image(nsImage: tag.menuDotImage(selected: currentTag == tag))
                        }
                    }
                }
                Divider()
                Button { vm.setTag(nil, for: [node.url]) } label: {
                    Label("Clear Tag", systemImage: "xmark.circle")
                }
            } label: {
                Label("Tags", systemImage: "tag")
            }
            Divider()
            Button { vm.showProperties(for: node.url) } label: {
                Label("Get Info / Properties", systemImage: "info.circle")
            }
            if !node.isRoot {
                Divider()
                Button(role: .destructive) { vm.trashSelection(paths: [node.url]) } label: {
                    Label("Move to Trash", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func favoriteContextMenu(url: URL, label: String, isPinnedItem: Bool) -> some View {
        let currentTag = vm.tag(for: url)
        Button { vm.navigate(to: url) } label: {
            Label("Open", systemImage: "folder")
        }
        Button { vm.openNewTab(dir: url) } label: {
            Label("Open in New Tab", systemImage: "plus.rectangle.on.folder")
        }
        if isPinnedItem {
            Button { vm.togglePin(url) } label: {
                Label("Unpin from Quick Access", systemImage: "pin.slash")
            }
        }
        Divider()
        Button { vm.openTerminalHere(dir: url) } label: {
            Label("Open in Terminal", systemImage: "terminal")
        }
        Button { MacSystemActions.revealInFinder([url]) } label: {
            Label("Reveal in Finder", systemImage: "magnifyingglass")
        }
        Button { vm.copyPath(url) } label: {
            Label("Copy as Path", systemImage: "link")
        }
        if vm.clipboard != nil {
            Divider()
            Button { vm.pasteInto(url) } label: {
                Label("Paste into \(label)", systemImage: "doc.on.clipboard")
            }
        }
        Divider()
        Menu {
            ForEach(FinderTag.allCases, id: \.self) { tag in
                Button {
                    vm.setTag(tag, for: [url])
                } label: {
                    Label {
                        Text(tag.label)
                    } icon: {
                        Image(nsImage: tag.menuDotImage(selected: currentTag == tag))
                    }
                }
            }
            Divider()
            Button { vm.setTag(nil, for: [url]) } label: {
                Label("Clear Tag", systemImage: "xmark.circle")
            }
        } label: {
            Label("Tags", systemImage: "tag")
        }
        Divider()
        Button { vm.showProperties(for: url) } label: {
            Label("Get Info / Properties", systemImage: "info.circle")
        }
    }

    private func sectionHeader(_ title: String, palette: Palette) -> some View {
        Text(title)
            .font(AppFonts.ui(10, weight: .bold))
            .tracking(0.8)
            .foregroundStyle(palette.textMuted)
            .padding(.horizontal, 8)
            .padding(.bottom, 2)
    }

    private func sidebarRow(
        icon: String,
        iconColor: Color,
        title: String,
        isActive: Bool,
        palette: Palette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5))
                    .foregroundStyle(iconColor)
                    .frame(width: 16)
                Text(title)
                    .font(AppFonts.ui(12.5, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                    .fill(isActive ? palette.bgSelected : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                    .stroke(isActive ? palette.accent.opacity(0.6) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private final class FolderTreeResizeBox: ObservableObject {
    @Published var isHovered: Bool = false
    @Published var isDragging: Bool = false
    var dragStartHeight: CGFloat? = nil
    var cursorPushed: Bool = false
}

@MainActor
private struct FolderTreeResizeHandle: View {
    let currentHeight: CGFloat
    let palette: Palette
    let onResize: (CGFloat) -> Void
    let onReset: () -> Void

    @StateObject private var box = FolderTreeResizeBox()

    var body: some View {
        ZStack {
            Rectangle()
                .fill(palette.border.opacity(box.isHovered || box.isDragging ? 0.9 : 0.45))
                .frame(height: 1)
            Capsule()
                .fill(box.isDragging ? palette.accent : (box.isHovered ? palette.textSecondary : palette.textMuted.opacity(0.45)))
                .frame(width: 28, height: 3)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 9)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .onHover { hovering in
            box.isHovered = hovering
            if hovering && !box.cursorPushed {
                NSCursor.resizeUpDown.push()
                box.cursorPushed = true
            } else if !hovering && !box.isDragging && box.cursorPushed {
                NSCursor.pop()
                box.cursorPushed = false
            }
        }
        .onDisappear {
            if box.cursorPushed {
                NSCursor.pop()
                box.cursorPushed = false
            }
            box.isDragging = false
            box.dragStartHeight = nil
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if box.dragStartHeight == nil {
                        box.dragStartHeight = currentHeight
                        box.isDragging = true
                    }
                    if let start = box.dragStartHeight {
                        onResize(start + value.translation.height)
                    }
                }
                .onEnded { _ in
                    box.dragStartHeight = nil
                    box.isDragging = false
                    if !box.isHovered && box.cursorPushed {
                        NSCursor.pop()
                        box.cursorPushed = false
                    }
                }
        )
        .onTapGesture(count: 2) {
            onReset()
        }
        .help("Drag up/down to resize Folder Tree height (Double-click to reset)")
        .accessibilityLabel("Resize Folder Tree Height")
    }
}
