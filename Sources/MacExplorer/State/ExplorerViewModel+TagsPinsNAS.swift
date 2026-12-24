import Foundation
import SwiftUI
import AppKit

extension ExplorerViewModel {
    // MARK: - Tags & Pins

    public func tag(for url: URL) -> FinderTag? {
        userStore.tag(for: url)
    }

    public func setTag(_ tag: FinderTag?, for paths: [URL]) {
        guard !paths.isEmpty else { return }
        do {
            try userStore.setTags(paths: paths, tag: tag)
            tagVersion &+= 1
            if let tag {
                showToast("Tagged \(paths.count) item(s) as \(tag.label)")
            } else {
                showToast("Cleared tag on \(paths.count) item(s)")
            }
            if let activeTag = activeTagView {
                openTagView(activeTag)
            }
        } catch {
            showToast("Cannot save tag: \(error.localizedDescription)", isError: true)
        }
    }

    public func openTagView(_ tag: FinderTag) {
        guard activeTabIndex < tabs.count else { return }
        activeTagView = tag
        let paths = userStore.paths(with: tag)
        let tabID = tabs[activeTabIndex].id
        let gen = tabs[activeTabIndex].resetForLoad()
        let worker = fsWorker
        Task.detached {
            let entries = await worker.listEntries(for: paths)
            await MainActor.run { [weak self] in
                guard let self,
                      let idx = self.tabs.firstIndex(where: { $0.id == tabID }),
                      self.tabs[idx].loadGen == gen else { return }
                self.tabs[idx].entries = entries
                self.tabs[idx].loading = false
                self.tabs[idx].rebuildView()
            }
        }
    }

    public func togglePin(_ url: URL) {
        do {
            let pinned = try userStore.togglePin(url)
            pinnedFolders = userStore.pinnedFolders
            showToast(pinned ? "Pinned '\(url.lastPathComponent)' to Favorites" : "Unpinned '\(url.lastPathComponent)'")
        } catch {
            showToast("Cannot update pin: \(error.localizedDescription)", isError: true)
        }
    }

    public func isPinned(_ url: URL) -> Bool {
        userStore.isPinned(url)
    }

    // MARK: - LAN Discovery (Bonjour / mDNS)

    public func startLANDiscovery() {
        guard !nasDiscoveryActive else { return }
        enqueueDiscoveryTransition(active: true)
    }

    public func stopLANDiscovery() {
        guard nasDiscoveryActive || isScanningLAN || nasDiscoveryLifecycleTask != nil else { return }
        enqueueDiscoveryTransition(active: false)
    }

    public func refreshLANDiscovery() {
        discoveredHosts = []
        nasDiscoveryActive = true
        isScanningLAN = true
        nasDiscoveryTimeoutTask?.cancel()
        nasDiscoveryTimeoutTask = nil

        let priorTask = nasDiscoveryLifecycleTask
        let discoverer = networkDiscoverer
        nasDiscoveryLifecycleTask = Task { @MainActor [weak self] in
            _ = await priorTask?.result
            guard let self, self.nasDiscoveryActive else { return }
            await discoverer.stopDiscovery()
            guard self.nasDiscoveryActive else { return }
            await discoverer.startDiscovery { [weak self] hosts in
                Task { @MainActor [weak self] in
                    guard let self, self.nasDiscoveryActive else { return }
                    self.discoveredHosts = hosts
                    self.isScanningLAN = false
                }
            }
            self.scheduleDiscoveryScanTimeout()
        }
    }

    private func enqueueDiscoveryTransition(active: Bool) {
        nasDiscoveryActive = active
        isScanningLAN = active
        nasDiscoveryTimeoutTask?.cancel()
        nasDiscoveryTimeoutTask = nil

        let priorTask = nasDiscoveryLifecycleTask
        let discoverer = networkDiscoverer
        nasDiscoveryLifecycleTask = Task { @MainActor [weak self] in
            _ = await priorTask?.result
            guard let self else { return }
            if active {
                guard self.nasDiscoveryActive else { return }
                await discoverer.startDiscovery { [weak self] hosts in
                    Task { @MainActor [weak self] in
                        guard let self, self.nasDiscoveryActive else { return }
                        self.discoveredHosts = hosts
                        self.isScanningLAN = false
                    }
                }
                self.scheduleDiscoveryScanTimeout()
            } else {
                guard !self.nasDiscoveryActive else { return }
                await discoverer.stopDiscovery()
            }
        }
    }

    private func scheduleDiscoveryScanTimeout() {
        nasDiscoveryTimeoutTask?.cancel()
        nasDiscoveryTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled, self.nasDiscoveryActive else { return }
            self.isScanningLAN = false
        }
    }

    // MARK: - Connect / Edit NAS Modal

    public func openConnectNASModal() {
        openAddNASModal(prefillFrom: nil)
    }

    public func openAddNASModal(prefillFrom host: DiscoveredNetworkHost? = nil) {
        cancelNASModalTasks()
        nasModalMode = .add
        nasDiscoveredShares = []
        nasIsLoadingShares = false
        nasSharesAuthRequired = false
        nasShowHiddenShares = false
        nasIsConnecting = false
        nasModalError = nil

        if let host {
            nasModalProtocol = host.protocolKind
            nasModalLabel = host.name
            nasModalAuthMode = host.protocolKind.supportsCredentials ? .registered : .guest
            nasModalUsername = ""
            nasModalPassword = ""
            nasModalSavePassword = true
            let initialHost = host.resolvedHost ?? NetworkDiscoveryEngine.fallbackLocalHostname(for: host.name)
            nasModalAddress = Self.buildPrefillAddress(
                protocolKind: host.protocolKind,
                host: initialHost,
                port: host.port.map(Int.init),
                txtPath: host.txtPath
            )
            connectNASModalOpen = true

            if host.resolvedHost == nil {
                let discoverer = networkDiscoverer
                let prefillBeforeResolve = nasModalAddress
                nasResolveTask = Task { @MainActor [weak self] in
                    let resolved = await discoverer.resolveHost(host, timeoutSeconds: 3.0)
                    guard let self, !Task.isCancelled, self.connectNASModalOpen else { return }
                    if let resolvedHost = resolved.resolvedHost, self.nasModalAddress == prefillBeforeResolve {
                        self.nasModalAddress = Self.buildPrefillAddress(
                            protocolKind: resolved.protocolKind,
                            host: resolvedHost,
                            port: resolved.port.map(Int.init),
                            txtPath: resolved.txtPath
                        )
                    }
                    if self.nasModalProtocol.supportsShareEnumeration {
                        self.browseSharesForModal()
                    }
                }
            } else if host.protocolKind.supportsShareEnumeration {
                browseSharesForModal()
            }
        } else {
            nasModalProtocol = .smb
            nasModalAddress = "smb://"
            nasModalLabel = ""
            nasModalAuthMode = .registered
            nasModalUsername = ""
            nasModalPassword = ""
            nasModalSavePassword = true
            connectNASModalOpen = true
        }
    }

    public func openEditNASModal(_ location: NetworkLocation) {
        cancelNASModalTasks()
        nasModalMode = .edit(location)
        nasModalProtocol = location.protocolKind
        nasModalAddress = location.address
        nasModalLabel = location.label
        nasModalAuthMode = location.protocolKind.supportsCredentials ? location.authMode : .guest
        nasModalUsername = location.username ?? ""
        if location.protocolKind.supportsCredentials && location.authMode == .registered {
            let loaded = networkCredentialStore.loadPassword(
                for: location.id,
                account: credentialAccount(for: location.username)
            ) ?? ""
            nasModalPassword = loaded
            nasModalSavePassword = !loaded.isEmpty
        } else {
            nasModalPassword = ""
            nasModalSavePassword = true
        }
        nasDiscoveredShares = []
        nasIsLoadingShares = false
        nasSharesAuthRequired = false
        nasShowHiddenShares = false
        nasIsConnecting = false
        nasModalError = nil
        connectNASModalOpen = true
    }

    public func closeConnectNASModal() {
        cancelNASModalTasks()
        nasModalPassword = ""
        connectNASModalOpen = false
    }

    public func cancelNASModalTasks() {
        nasShareBrowseTask?.cancel()
        nasShareBrowseTask = nil
        nasConnectTask?.cancel()
        nasConnectTask = nil
        nasResolveTask?.cancel()
        nasResolveTask = nil
        nasIsLoadingShares = false
        nasIsConnecting = false
    }

    public func selectNASProtocol(_ proto: NetworkProtocol) {
        nasModalProtocol = proto
        nasModalError = nil
        nasDiscoveredShares = []
        nasSharesAuthRequired = false
        if !proto.supportsCredentials {
            nasModalAuthMode = .guest
        }

        let trimmed = nasModalAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            nasModalAddress = "\(proto.scheme)://"
            return
        }
        let knownPrefixes = ["smb://", "nfs://", "webdavs://", "webdav://", "https://", "http://"]
        let lower = trimmed.lowercased()
        for prefix in knownPrefixes where lower.hasPrefix(prefix) {
            let suffix = String(trimmed.dropFirst(prefix.count))
            nasModalAddress = "\(proto.scheme)://\(suffix)"
            return
        }
        if trimmed.hasPrefix("\\\\") || trimmed.hasPrefix("//") {
            let suffix = String(trimmed.dropFirst(2)).replacingOccurrences(of: "\\", with: "/")
            nasModalAddress = "\(proto.scheme)://\(suffix)"
        }
    }

    public func browseSharesForModal() {
        nasShareBrowseTask?.cancel()
        nasModalError = nil
        nasSharesAuthRequired = false
        nasDiscoveredShares = []

        switch normalizeNetworkAddress(
            nasModalAddress,
            defaultProtocol: nasModalProtocol,
            allowServerOnly: true
        ) {
        case .failure(let err):
            nasModalError = err
        case .success(let norm):
            nasModalProtocol = norm.protocolKind
            guard norm.protocolKind.supportsShareEnumeration else {
                nasModalError = NetworkDiscoveryError.unsupportedProtocol.errorDescription
                return
            }

            nasIsLoadingShares = true
            let authMode = norm.protocolKind.supportsCredentials ? nasModalAuthMode : .guest
            let cleanUser = nasModalUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let userParam: String? = (authMode == .registered)
                ? (cleanUser.isEmpty ? norm.extractedUsername : cleanUser)
                : nil
            let passParam: String? = (authMode == .registered && !nasModalPassword.isEmpty) ? nasModalPassword : nil
            let discoverer = networkDiscoverer

            nasShareBrowseTask = Task { @MainActor [weak self] in
                do {
                    let shares = try await discoverer.listShares(
                        protocolKind: norm.protocolKind,
                        host: norm.host,
                        port: norm.port,
                        authMode: authMode,
                        username: userParam,
                        password: passParam
                    )
                    guard let self, !Task.isCancelled else { return }
                    self.nasDiscoveredShares = shares
                    self.nasIsLoadingShares = false
                    if shares.isEmpty {
                        self.nasModalError = "Connected to server, but no shares were listed."
                    }
                } catch is CancellationError {
                    self?.nasIsLoadingShares = false
                } catch let err as NetworkDiscoveryError {
                    guard let self, !Task.isCancelled else { return }
                    self.nasIsLoadingShares = false
                    if err == .authRequired {
                        self.nasSharesAuthRequired = true
                    }
                    self.nasModalError = err.errorDescription
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.nasIsLoadingShares = false
                    self.nasModalError = error.localizedDescription
                }
            }
        }
    }

    public func selectDiscoveredShare(_ share: RemoteShareItem) {
        guard case .success(let norm) = normalizeNetworkAddress(
            nasModalAddress,
            defaultProtocol: nasModalProtocol,
            allowServerOnly: true
        ) else {
            return
        }
        let cleanShare = share.name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let portSuffix = norm.port.map { ":\($0)" } ?? ""
        let rawTarget = "\(norm.protocolKind.scheme)://\(norm.host)\(portSuffix)/\(cleanShare)"
        if case .success(let updated) = normalizeNetworkAddress(
            rawTarget,
            defaultProtocol: norm.protocolKind,
            allowServerOnly: false
        ) {
            nasModalAddress = updated.canonicalURL
        } else {
            nasModalAddress = rawTarget
        }
        if nasModalLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let shortName = cleanShare.split(separator: "/").last.map(String.init) ?? cleanShare
            if !shortName.isEmpty {
                nasModalLabel = shortName
            }
        }
        nasModalError = nil
    }

    public func chooseShareViaSystemPicker() {
        switch normalizeNetworkAddress(
            nasModalAddress,
            defaultProtocol: nasModalProtocol,
            allowServerOnly: true
        ) {
        case .failure(let err):
            nasModalError = err
        case .success(let norm):
            let portSuffix = norm.port.map { ":\($0)" } ?? ""
            let serverOnlyURL = "\(norm.protocolKind.scheme)://\(norm.host)\(portSuffix)"
            let authMode = norm.protocolKind.supportsCredentials ? nasModalAuthMode : .guest
            let cleanUser = nasModalUsername.trimmingCharacters(in: .whitespacesAndNewlines)
            let userParam: String? = (authMode == .registered)
                ? (cleanUser.isEmpty ? norm.extractedUsername : cleanUser)
                : nil
            let passParam: String? = (authMode == .registered && !nasModalPassword.isEmpty) ? nasModalPassword : nil

            nasConnectTask?.cancel()
            nasIsConnecting = true
            nasModalError = nil

            let mounter = networkMounter
            nasConnectTask = Task { @MainActor [weak self] in
                do {
                    let mountPoint = try await mounter.mount(
                        address: serverOnlyURL,
                        authMode: authMode,
                        username: userParam,
                        password: passParam,
                        allowSystemAuthUI: true,
                        timeoutSeconds: 30.0
                    )
                    guard let self, !Task.isCancelled else { return }
                    self.nasIsConnecting = false
                    self.connectNASModalOpen = false
                    await self.refreshVolumesAsync()
                    self.navigate(to: mountPoint)
                    self.showToast("Connected to '\(mountPoint.lastPathComponent)'")
                } catch is CancellationError {
                    self?.nasIsConnecting = false
                } catch let err as NetworkMountError where err == .cancelled {
                    self?.nasIsConnecting = false
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.nasIsConnecting = false
                    self.nasModalError = error.localizedDescription
                }
            }
        }
    }

    public func commitConnectNAS(connectAfterSave: Bool = true) {
        nasConnectTask?.cancel()
        nasConnectTask = Task { @MainActor [weak self] in
            await self?.performCommitConnectNAS(connectAfterSave: connectAfterSave)
        }
    }

    public func performCommitConnectNAS(connectAfterSave: Bool = true) async {
        nasModalError = nil
        let normalized: NormalizedNetworkAddress
        switch normalizeNetworkAddress(
            nasModalAddress,
            defaultProtocol: nasModalProtocol,
            allowServerOnly: false
        ) {
        case .success(let value):
            normalized = value
        case .failure(let err):
            nasModalError = err
            return
        }

        nasModalProtocol = normalized.protocolKind
        let cleanLabel = nasModalLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultLabel = normalized.path.isEmpty ? normalized.host : "\(normalized.host)\(normalized.path)"
        let finalLabel = cleanLabel.isEmpty ? defaultLabel : cleanLabel

        let effectiveAuthMode: NetworkAuthMode = normalized.protocolKind.supportsCredentials ? nasModalAuthMode : .guest
        let cleanUser = nasModalUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveUsername: String? = (effectiveAuthMode == .registered)
            ? (cleanUser.isEmpty ? normalized.extractedUsername : cleanUser)
            : nil

        let savedLocation: NetworkLocation
        do {
            switch nasModalMode {
            case .edit(let existing):
                if credentialAccount(for: existing.username) != credentialAccount(for: effectiveUsername) {
                    networkCredentialStore.deletePassword(
                        for: existing.id,
                        account: credentialAccount(for: existing.username)
                    )
                }
                if existing.address.caseInsensitiveCompare(normalized.canonicalURL) != .orderedSame
                    || existing.protocolKind != normalized.protocolKind {
                    sessionMountedDrives.removeValue(forKey: existing.id)
                }
                let updated = NetworkLocation(
                    id: existing.id,
                    label: finalLabel,
                    protocolKind: normalized.protocolKind,
                    address: normalized.canonicalURL,
                    authMode: effectiveAuthMode,
                    username: effectiveUsername
                )
                try userStore.updateNetworkLocation(updated)
                networkLocations = userStore.networkLocations
                savedLocation = networkLocations.first(where: { $0.id == existing.id }) ?? updated

            case .add:
                let existingMatch = userStore.networkLocations.first {
                    $0.address.caseInsensitiveCompare(normalized.canonicalURL) == .orderedSame
                }
                if let existingMatch {
                    if credentialAccount(for: existingMatch.username) != credentialAccount(for: effectiveUsername) {
                        networkCredentialStore.deletePassword(
                            for: existingMatch.id,
                            account: credentialAccount(for: existingMatch.username)
                        )
                    }
                    if existingMatch.protocolKind != normalized.protocolKind {
                        sessionMountedDrives.removeValue(forKey: existingMatch.id)
                    }
                }
                let candidate = NetworkLocation(
                    label: finalLabel,
                    protocolKind: normalized.protocolKind,
                    address: normalized.canonicalURL,
                    authMode: effectiveAuthMode,
                    username: effectiveUsername
                )
                try userStore.addNetworkLocation(candidate)
                networkLocations = userStore.networkLocations
                savedLocation = networkLocations.first(where: {
                    $0.address.caseInsensitiveCompare(normalized.canonicalURL) == .orderedSame
                }) ?? candidate
            }
        } catch {
            nasModalError = error.localizedDescription
            return
        }

        let account = credentialAccount(for: savedLocation.username)
        if normalized.protocolKind.supportsCredentials,
           effectiveAuthMode == .registered,
           nasModalSavePassword,
           !nasModalPassword.isEmpty {
            networkCredentialStore.savePassword(nasModalPassword, for: savedLocation.id, account: account)
        } else {
            networkCredentialStore.deletePassword(for: savedLocation.id, account: account)
        }

        if !connectAfterSave {
            closeConnectNASModal()
            showToast("Saved '\(savedLocation.label)'")
            return
        }

        if let alreadyMounted = mountedDrive(for: savedLocation) {
            closeConnectNASModal()
            navigate(to: alreadyMounted.root)
            return
        }

        nasIsConnecting = true
        let passwordToUse: String? = (effectiveAuthMode == .registered && !nasModalPassword.isEmpty) ? nasModalPassword : nil
        do {
            let mountPoint = try await networkMounter.mount(
                address: savedLocation.address,
                authMode: savedLocation.authMode,
                username: savedLocation.username,
                password: passwordToUse,
                allowSystemAuthUI: false,
                timeoutSeconds: 15.0
            )
            guard !Task.isCancelled else {
                nasIsConnecting = false
                return
            }
            nasIsConnecting = false
            connectNASModalOpen = false
            recordOptimisticMount(mountPoint: mountPoint, for: savedLocation)
            await refreshVolumesAsync()
            navigate(to: mountPoint)
            showToast("Connected to '\(savedLocation.label)'")
        } catch is CancellationError {
            nasIsConnecting = false
        } catch let err as NetworkMountError where err == .cancelled {
            nasIsConnecting = false
        } catch {
            guard !Task.isCancelled else {
                nasIsConnecting = false
                return
            }
            nasIsConnecting = false
            nasModalError = error.localizedDescription
        }
    }

    // MARK: - Saved NAS Actions (Open / Connect / Disconnect / Remove)

    public func connectOrOpenSavedNAS(_ location: NetworkLocation, openInNewTab: Bool = false) {
        Task { @MainActor [weak self] in
            await self?.performConnectOrOpenSavedNAS(location, openInNewTab: openInNewTab)
        }
    }

    public func performConnectOrOpenSavedNAS(_ location: NetworkLocation, openInNewTab: Bool = false) async {
        if let drive = mountedDrive(for: location) {
            if openInNewTab {
                openNewTab(dir: drive.root)
            } else {
                navigate(to: drive.root)
            }
            return
        }

        guard !connectingLocationIDs.contains(location.id) else { return }
        connectingLocationIDs.insert(location.id)
        defer {
            connectingLocationIDs.remove(location.id)
        }

        let password: String? = (location.protocolKind.supportsCredentials && location.authMode == .registered)
            ? networkCredentialStore.loadPassword(for: location.id, account: credentialAccount(for: location.username))
            : nil

        do {
            let mountPoint = try await networkMounter.mount(
                address: location.address,
                authMode: location.authMode,
                username: location.username,
                password: password,
                allowSystemAuthUI: false,
                timeoutSeconds: 15.0
            )
            recordOptimisticMount(mountPoint: mountPoint, for: location)
            await refreshVolumesAsync()
            if openInNewTab {
                openNewTab(dir: mountPoint)
            } else {
                navigate(to: mountPoint)
            }
            showToast("Connected to '\(location.label)'")
        } catch let err as NetworkMountError where err == .cancelled {
            return
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func disconnectNetworkLocation(_ location: NetworkLocation) {
        Task { @MainActor [weak self] in
            await self?.performDisconnectNetworkLocation(location)
        }
    }

    public func performDisconnectNetworkLocation(_ location: NetworkLocation) async {
        guard let drive = mountedDrive(for: location) else {
            showToast("'\(location.label)' is not mounted")
            return
        }
        let mountPoint = drive.root.standardizedFileURL
        resetOpenViewsInsideVolume(mountPoint)
        sessionMountedDrives.removeValue(forKey: location.id)
        drives.removeAll { $0.root.standardizedFileURL == mountPoint }

        do {
            try await networkMounter.unmount(mountPoint: mountPoint)
            showToast("Disconnected '\(location.label)'")
            await refreshVolumesAsync()
        } catch {
            showToast(error.localizedDescription, isError: true)
            await refreshVolumesAsync()
        }
    }

    public func removeNetworkLocation(_ location: NetworkLocation) {
        sessionMountedDrives.removeValue(forKey: location.id)
        networkCredentialStore.deletePassword(
            for: location.id,
            account: credentialAccount(for: location.username)
        )
        try? userStore.removeNetworkLocation(id: location.id)
        networkLocations = userStore.networkLocations
        showToast("Removed '\(location.label)'")
    }

    public func removeNetworkLocation(_ address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        for loc in networkLocations where loc.address.caseInsensitiveCompare(trimmed) == .orderedSame {
            sessionMountedDrives.removeValue(forKey: loc.id)
            networkCredentialStore.deletePassword(
                for: loc.id,
                account: credentialAccount(for: loc.username)
            )
        }
        try? userStore.removeNetworkLocation(address: address)
        networkLocations = userStore.networkLocations
    }

    public func copyNetworkAddress(_ address: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(address, forType: .string)
        showToast("Copied network address")
    }

    // MARK: - Mounted Matching & Volume Cleanup Helpers

    public func mountedDrive(for location: NetworkLocation) -> DriveInfo? {
        if let matched = NetworkLocationMatcher.mountedDrive(for: location, in: drives) {
            return matched
        }
        if let sessionDrive = sessionMountedDrives[location.id],
           NetworkLocationMatcher.mountedDrive(for: location, in: [sessionDrive]) != nil {
            return sessionDrive
        }
        return nil
    }

    public func matchedNASLocation(for url: URL) -> NetworkLocation? {
        let std = url.standardizedFileURL
        for loc in networkLocations {
            if let drive = mountedDrive(for: loc),
               NetworkLocationMatcher.isPath(std, insideVolume: drive.root) {
                return loc
            }
        }
        let isOnLocalVolume = drives.contains { drv in
            !drv.isNetwork && drv.root.path != "/" && NetworkLocationMatcher.isPath(std, insideVolume: drv.root)
        }
        if isOnLocalVolume {
            return nil
        }
        if std.path.hasPrefix("/Volumes/") {
            let comps = std.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            if comps.count >= 2 {
                let volName = comps[1]
                for loc in networkLocations {
                    if case .success(let norm) = normalizeNetworkAddress(
                        loc.address,
                        defaultProtocol: loc.protocolKind,
                        allowServerOnly: true
                    ) {
                        let lastSeg = norm.path.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init)
                        if let lastSeg, lastSeg.caseInsensitiveCompare(volName) == .orderedSame {
                            return loc
                        }
                    }
                    if loc.label.caseInsensitiveCompare(volName) == .orderedSame {
                        return loc
                    }
                }
            }
        }
        return nil
    }

    func recordOptimisticMount(mountPoint: URL, for location: NetworkLocation) {
        let std = mountPoint.standardizedFileURL
        let optimistic = DriveInfo(
            name: std.lastPathComponent.isEmpty ? location.label : std.lastPathComponent,
            root: std,
            formatName: location.protocolKind.displayName,
            totalBytes: 0,
            freeBytes: 0,
            isNetwork: true,
            isRemovable: false,
            isNTFS: false,
            isReadOnly: false,
            deviceNode: nil,
            linuxSourceDevice: nil,
            remoteURL: location.address
        )
        sessionMountedDrives[location.id] = optimistic
        if !drives.contains(where: { $0.root.standardizedFileURL == std }) {
            drives.append(optimistic)
        }
    }

    func resetOpenViewsInsideVolume(_ mountRoot: URL) {
        let stdRoot = mountRoot.standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL

        for idx in tabs.indices {
            if NetworkLocationMatcher.isPath(tabs[idx].currentDir, insideVolume: stdRoot) {
                if idx == activeTabIndex {
                    navigate(to: home)
                } else {
                    tabs[idx].isPhotosLibrary = false
                    tabs[idx].activeTag = nil
                    let gen = tabs[idx].navigateTo(home)
                    applySavedFolderPreference(for: home, tabIndex: idx)
                    loadDirectory(forTabID: tabs[idx].id, genID: gen, url: home)
                }
            }
        }

        secondaryHistory.removeAll { NetworkLocationMatcher.isPath($0, insideVolume: stdRoot) }
        if NetworkLocationMatcher.isPath(secondaryDir, insideVolume: stdRoot) {
            if showSplitPane {
                loadSecondaryDirectory(home)
            } else {
                secondaryDir = home
                secondaryEntries = []
                secondarySelectedPath = nil
            }
        }

        if let previewURL = previewTargetURL,
           NetworkLocationMatcher.isPath(previewURL, insideVolume: stdRoot) {
            clearPreview()
        }

        columnCache = columnCache.filter { !NetworkLocationMatcher.isPath($0.key, insideVolume: stdRoot) }
        columnRequested = columnRequested.filter { !NetworkLocationMatcher.isPath($0, insideVolume: stdRoot) }
    }

    private func credentialAccount(for username: String?) -> String {
        (username ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func buildPrefillAddress(
        protocolKind: NetworkProtocol,
        host: String,
        port: Int?,
        txtPath: String?
    ) -> String {
        let portSuffix: String
        if let port, port > 0, port != protocolKind.defaultPort {
            portSuffix = ":\(port)"
        } else {
            portSuffix = ""
        }
        let cleanTxt = txtPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pathPart: String
        if !cleanTxt.isEmpty {
            pathPart = cleanTxt.hasPrefix("/") ? cleanTxt : "/\(cleanTxt)"
        } else if protocolKind == .smb || protocolKind == .nfs {
            pathPart = "/"
        } else {
            pathPart = ""
        }
        return "\(protocolKind.scheme)://\(host)\(portSuffix)\(pathPart)"
    }
}
