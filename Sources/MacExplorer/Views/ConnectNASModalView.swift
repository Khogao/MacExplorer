import SwiftUI

@MainActor
public struct ConnectNASModalView: View {
    @ObservedObject var vm: ExplorerViewModel
    @FocusState private var addressFieldFocused: Bool

    public init(vm: ExplorerViewModel) {
        self.vm = vm
    }

    private var isEditMode: Bool {
        if case .edit = vm.nasModalMode { return true }
        return false
    }

    private var addressPlaceholder: String {
        switch vm.nasModalProtocol {
        case .smb:
            return "smb://192.168.1.10/Share"
        case .nfs:
            return "nfs://192.168.1.10/volume1/share"
        case .webdav:
            return "http://192.168.1.10:5005/dav"
        case .webdavs:
            return "https://nas.local:5006/dav"
        }
    }

    public var body: some View {
        let p = vm.palette

        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture {
                    vm.closeConnectNASModal()
                }

            VStack(alignment: .leading, spacing: 12) {
                // Header
                HStack(spacing: 8) {
                    Image(systemName: vm.nasModalProtocol.sfSymbol)
                        .font(.system(size: 16))
                        .foregroundStyle(p.accent)
                        .accessibilityHidden(true)

                    Text(isEditMode ? "Edit Network Server" : "Connect to Network Server")
                        .font(AppFonts.ui(15, weight: .bold))
                        .foregroundStyle(p.textPrimary)

                    Spacer()

                    Button {
                        vm.closeConnectNASModal()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .padding(5)
                            .background(Circle().fill(p.bgCard))
                    }
                    .buttonStyle(.plain)
                    .help("Close Network Server Dialog (Esc)")
                    .accessibilityLabel("Close Network Server Dialog")
                }

                Divider().overlay(p.border)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 12) {
                        // Protocol Selector
                VStack(alignment: .leading, spacing: 5) {
                    Text("Protocol")
                        .font(AppFonts.ui(11.5, weight: .semibold))
                        .foregroundStyle(p.textSecondary)

                    Picker(
                        "Protocol",
                        selection: Binding(
                            get: { vm.nasModalProtocol },
                            set: { vm.selectNASProtocol($0) }
                        )
                    ) {
                        ForEach(NetworkProtocol.allCases, id: \.self) { proto in
                            Text(proto.displayName).tag(proto)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Network Protocol")
                }

                // Discovered on LAN Quick-Pick (Add mode)
                if !isEditMode {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("Discovered on LAN")
                                .font(AppFonts.ui(11.5, weight: .semibold))
                                .foregroundStyle(p.textSecondary)

                            if vm.isScanningLAN {
                                ProgressView()
                                    .controlSize(.mini)
                            }

                            Spacer()

                            Button {
                                vm.refreshLANDiscovery()
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10.5))
                                    Text("Rescan")
                                        .font(AppFonts.ui(11, weight: .medium))
                                }
                                .foregroundStyle(p.accent)
                            }
                            .buttonStyle(.plain)
                            .help("Rescan local network for Bonjour servers")
                            .accessibilityLabel("Rescan local network for servers")
                        }

                        if vm.discoveredHosts.isEmpty {
                            Text(vm.isScanningLAN ? "Scanning local network via Bonjour…" : "No LAN servers discovered automatically. Enter address below.")
                                .font(AppFonts.ui(11.5))
                                .foregroundStyle(p.textMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(vm.discoveredHosts) { host in
                                        Button {
                                            vm.openAddNASModal(prefillFrom: host)
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: host.protocolKind.sfSymbol)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(p.accent)
                                                Text(host.name)
                                                    .font(AppFonts.ui(11.5, weight: .medium))
                                                    .foregroundStyle(p.textPrimary)
                                                    .lineLimit(1)
                                                Text(host.protocolKind.displayName)
                                                    .font(AppFonts.mono(9.5, weight: .semibold))
                                                    .foregroundStyle(p.textMuted)
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 1)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                                                            .fill(p.bgCanvas)
                                                    )
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(
                                                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                                    .fill(p.bgCard)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                                    .stroke(p.border, lineWidth: 1)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                        .help("Use \(host.name) (\(host.protocolKind.displayName))")
                                        .accessibilityLabel("Select LAN server \(host.name) via \(host.protocolKind.displayName)")
                                    }
                                }
                            }
                        }
                    }
                }

                // Server Address & Browse Shares
                VStack(alignment: .leading, spacing: 5) {
                    Text("Server Address")
                        .font(AppFonts.ui(11.5, weight: .semibold))
                        .foregroundStyle(p.textSecondary)

                    HStack(spacing: 8) {
                        TextField(addressPlaceholder, text: $vm.nasModalAddress)
                            .textFieldStyle(.roundedBorder)
                            .font(AppFonts.mono(12))
                            .focused($addressFieldFocused)
                            .onSubmit {
                                if !vm.nasIsConnecting {
                                    vm.commitConnectNAS(connectAfterSave: true)
                                }
                            }
                            .onExitCommand {
                                vm.closeConnectNASModal()
                            }

                        if vm.nasModalProtocol.supportsShareEnumeration {
                            Button {
                                vm.browseSharesForModal()
                            } label: {
                                HStack(spacing: 4) {
                                    if vm.nasIsLoadingShares {
                                        ProgressView()
                                            .controlSize(.mini)
                                    } else {
                                        Image(systemName: "list.bullet.rectangle")
                                            .font(.system(size: 11))
                                    }
                                    Text("Browse Shares")
                                        .font(AppFonts.ui(11.5, weight: .medium))
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(vm.nasIsLoadingShares || vm.nasIsConnecting)
                            .help("List shared folders or exports on this server")
                            .accessibilityLabel("Browse Shares on server")
                        }
                    }
                }

                // Discovered Shares / Auth Fallback
                if vm.nasIsLoadingShares || !vm.nasDiscoveredShares.isEmpty || vm.nasSharesAuthRequired {
                    sharesSection(palette: p)
                }

                // Optional Label
                VStack(alignment: .leading, spacing: 5) {
                    Text("Label (optional)")
                        .font(AppFonts.ui(11.5, weight: .semibold))
                        .foregroundStyle(p.textSecondary)

                    TextField("e.g. Home NAS", text: $vm.nasModalLabel)
                        .textFieldStyle(.roundedBorder)
                        .font(AppFonts.ui(12.5))
                        .onExitCommand {
                            vm.closeConnectNASModal()
                        }
                }

                // Authentication (SMB / WebDAV / WebDAVS)
                if vm.nasModalProtocol.supportsCredentials {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Authentication")
                                .font(AppFonts.ui(11.5, weight: .semibold))
                                .foregroundStyle(p.textSecondary)
                            Spacer()
                        }

                        Picker("Authentication", selection: $vm.nasModalAuthMode) {
                            Text("Registered User").tag(NetworkAuthMode.registered)
                            Text("Guest").tag(NetworkAuthMode.guest)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .accessibilityLabel("Authentication Mode")

                        if vm.nasModalAuthMode == .registered {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Username")
                                        .font(AppFonts.ui(11))
                                        .foregroundStyle(p.textSecondary)
                                    TextField("username", text: $vm.nasModalUsername)
                                        .textFieldStyle(.roundedBorder)
                                        .font(AppFonts.ui(12.5))
                                        .onExitCommand {
                                            vm.closeConnectNASModal()
                                        }
                                }

                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Password")
                                        .font(AppFonts.ui(11))
                                        .foregroundStyle(p.textSecondary)
                                    SecureField("password", text: $vm.nasModalPassword)
                                        .textFieldStyle(.roundedBorder)
                                        .font(AppFonts.ui(12.5))
                                        .onSubmit {
                                            if !vm.nasIsConnecting {
                                                vm.commitConnectNAS(connectAfterSave: true)
                                            }
                                        }
                                        .onExitCommand {
                                            vm.closeConnectNASModal()
                                        }
                                }
                            }

                            Toggle("Save password in macOS Keychain", isOn: $vm.nasModalSavePassword)
                                .toggleStyle(.checkbox)
                                .font(AppFonts.ui(11.5))
                                .foregroundStyle(p.textSecondary)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                            .fill(p.bgCard.opacity(0.65))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                            .stroke(p.border.opacity(0.7), lineWidth: 1)
                    )
                }

                // Inline Error Message
                if let err = vm.nasModalError, !err.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(p.danger)
                            .accessibilityHidden(true)
                        Text(err)
                            .font(AppFonts.ui(11.5))
                            .foregroundStyle(p.danger)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(9)
                    .background(
                        RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                            .fill(p.danger.opacity(0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                            .stroke(p.danger.opacity(0.35), lineWidth: 1)
                    )
                }
                    }
                    .padding(.vertical, 2)
                }

                Divider().overlay(p.border)

                // Footer Actions
                HStack(spacing: 8) {
                    if vm.nasIsConnecting {
                        ProgressView()
                            .controlSize(.small)
                        Text("Connecting…")
                            .font(AppFonts.ui(12))
                            .foregroundStyle(p.textSecondary)
                    }

                    Spacer()

                    Button("Cancel") {
                        vm.closeConnectNASModal()
                    }
                    .keyboardShortcut(.cancelAction)

                    if isEditMode {
                        Button("Save") {
                            vm.commitConnectNAS(connectAfterSave: false)
                        }
                        .disabled(vm.nasIsConnecting)

                        Button("Save & Connect") {
                            vm.commitConnectNAS(connectAfterSave: true)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)
                        .disabled(vm.nasIsConnecting)
                    } else {
                        Button("Connect") {
                            vm.commitConnectNAS(connectAfterSave: true)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)
                        .disabled(vm.nasIsConnecting)
                    }
                }
            }
            .padding(18)
            .frame(minWidth: 460, maxWidth: 520, maxHeight: 540)
            .liquidGlassRounded(AppRadius.modal, interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
            .padding(.horizontal, 24)
        }
        .onAppear {
            DispatchQueue.main.async {
                addressFieldFocused = true
            }
            if !vm.isScanningLAN && vm.discoveredHosts.isEmpty {
                vm.startLANDiscovery()
            }
        }
        .onDisappear {
            vm.cancelNASModalTasks()
        }
    }

    @ViewBuilder
    private func sharesSection(palette p: Palette) -> some View {
        let hasHidden = vm.nasDiscoveredShares.contains(where: \.isHiddenAdminShare)
        let visibleShares = vm.nasShowHiddenShares
            ? vm.nasDiscoveredShares
            : vm.nasDiscoveredShares.filter { !$0.isHiddenAdminShare }

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Available Shares")
                    .font(AppFonts.ui(11.5, weight: .semibold))
                    .foregroundStyle(p.textSecondary)
                Spacer()
                if hasHidden {
                    Toggle("Show hidden ($)", isOn: $vm.nasShowHiddenShares)
                        .toggleStyle(.checkbox)
                        .font(AppFonts.ui(11))
                        .foregroundStyle(p.textMuted)
                }
            }

            if vm.nasIsLoadingShares {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Querying available shares…")
                        .font(AppFonts.ui(12))
                        .foregroundStyle(p.textSecondary)
                }
                .padding(.vertical, 6)
            } else if vm.nasSharesAuthRequired {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 14))
                        .foregroundStyle(p.warning)
                        .accessibilityHidden(true)

                    Text("Server requires authentication to browse shares. Enter username/share manually or use the system share picker.")
                        .font(AppFonts.ui(11.5))
                        .foregroundStyle(p.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    Button("Choose Share…") {
                        vm.chooseShareViaSystemPicker()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vm.nasIsConnecting)
                    .help("Open macOS share picker for this server")
                    .accessibilityLabel("Choose Share via macOS Picker")
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                        .fill(p.bgCard)
                )
            } else if visibleShares.isEmpty && hasHidden {
                Text("Only hidden administrative shares ($) were returned. Enable \"Show hidden ($)\" to view them.")
                    .font(AppFonts.ui(11.5))
                    .foregroundStyle(p.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !visibleShares.isEmpty {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 3) {
                        ForEach(visibleShares) { share in
                            Button {
                                vm.selectDiscoveredShare(share)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: vm.nasModalProtocol == .nfs ? "externaldrive.connected.to.line.below" : "folder.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(p.folder)
                                        .frame(width: 16)

                                    Text(share.name)
                                        .font(AppFonts.ui(12, weight: .medium))
                                        .foregroundStyle(p.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    if !share.comment.isEmpty {
                                        Text(share.comment)
                                            .font(AppFonts.ui(11))
                                            .foregroundStyle(p.textMuted)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    Text(share.kindLabel)
                                        .font(AppFonts.mono(10))
                                        .foregroundStyle(p.textMuted)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            RoundedRectangle(cornerRadius: AppRadius.chip, style: .continuous)
                                                .fill(p.bgCanvas)
                                        )
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                        .fill(p.bgCard)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 132)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .fill(p.bgCard.opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .stroke(p.border.opacity(0.7), lineWidth: 1)
        )
    }
}
