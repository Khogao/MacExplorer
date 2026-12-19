import Testing
import Foundation
@testable import MacExplorer

/// `diskutil list -plist external` as recorded on a Mac with a Fedora disk (EFI + 2 GB /boot + 1 TB Btrfs) and an NTFS disk.
private let diskutilPlist = """
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>AllDisksAndPartitions</key><array>
<dict><key>DeviceIdentifier</key><string>disk4</string><key>Partitions</key><array>
  <dict><key>Content</key><string>Microsoft Basic Data</string><key>DeviceIdentifier</key><string>disk4s1</string><key>Size</key><integer>500107827200</integer></dict>
</array></dict>
<dict><key>DeviceIdentifier</key><string>disk5</string><key>Partitions</key><array>
  <dict><key>Content</key><string>EFI</string><key>DeviceIdentifier</key><string>disk5s1</string><key>Size</key><integer>629145600</integer></dict>
  <dict><key>Content</key><string>Linux Filesystem</string><key>DeviceIdentifier</key><string>disk5s2</string><key>Size</key><integer>2147483648</integer></dict>
  <dict><key>Content</key><string>Linux Filesystem</string><key>DeviceIdentifier</key><string>disk5s3</string><key>Size</key><integer>1021431513088</integer></dict>
  <dict><key>Content</key><string>Linux Swap</string><key>DeviceIdentifier</key><string>disk5s4</string><key>Size</key><integer>8589934592</integer></dict>
  <dict><key>Content</key><string>Linux Filesystem</string><key>DeviceIdentifier</key><string>disk5s5; rm -rf ~</string><key>Size</key><integer>8589934592</integer></dict>
</array></dict>
</array></dict></plist>
"""

@Test func linuxPartitionsParseSkipSwapAndRejectUnsafeIdentifiers() {
    let parts = LinuxVolumeInfo.parsePartitions(plist: Data(diskutilPlist.utf8))
    #expect(parts.map(\.deviceNode) == ["/dev/disk5s2", "/dev/disk5s3"])
    #expect(parts.last?.sizeBytes == 1_021_431_513_088)
    #expect(parts.last?.name.hasPrefix("Linux · ") == true)
    #expect(parts.last?.name.hasSuffix("(disk5s3)") == true)
}

@Test func linuxPartitionsHideMountedAndSmallBootPartitions() {
    let parts = LinuxVolumeInfo.parsePartitions(plist: Data(diskutilPlist.utf8))
    // Nothing mounted: the 2 GB /boot partition is still hidden, the 1 TB data partition is listed.
    #expect(LinuxVolumeInfo.visiblePartitions(parts, mountedDevices: []).map(\.deviceNode) == ["/dev/disk5s3"])
    // Mounted through anylinuxfs (`disk5s3.local:/mnt/fedora`): not listed a second time.
    let mounted: Set<String> = [LinuxVolumeInfo.anylinuxfsSourceDevice(mountedFrom: "disk5s3.local:/mnt/fedora") ?? ""]
    #expect(LinuxVolumeInfo.visiblePartitions(parts, mountedDevices: mounted).isEmpty)
}

@Test func localLinuxNFSIsRecognisedAndRealNetworkSharesAreNot() {
    #expect(LinuxVolumeInfo.anylinuxfsSourceDevice(mountedFrom: "disk5s3.local:/mnt/fedora") == "/dev/disk5s3")
    #expect(LinuxVolumeInfo.isLocalLinuxNFS(mountedFrom: "disk5s3.local:/mnt/fedora", fsType: "nfs"))
    #expect(LinuxVolumeInfo.isLocalLinuxNFS(mountedFrom: "localhost:/export", fsType: "nfs"))
    #expect(LinuxVolumeInfo.isLocalLinuxNFS(mountedFrom: "127.0.0.1:/export", fsType: "nfs"))
    // A real NAS, an SMB share, or a disk-named host that is not anylinuxfs' `.local` form.
    #expect(!LinuxVolumeInfo.isLocalLinuxNFS(mountedFrom: "nas.lan:/volume1/media", fsType: "nfs"))
    #expect(!LinuxVolumeInfo.isLocalLinuxNFS(mountedFrom: "//phi@nas/share", fsType: "smbfs"))
    #expect(LinuxVolumeInfo.anylinuxfsSourceDevice(mountedFrom: "disk5s3.example.com:/x") == nil)
}

@Test func anylinuxfsStatusGivesTheLinuxBadge() {
    let status = "/dev/disk5s3 on /Volumes/fedora (btrfs, mounted by phile) VM[cpus: 1, ram: 512 MiB]\n"
        + "/dev/disk6s1 on /Volumes/Data Disk (ext4) VM[cpus: 1, ram: 512 MiB]\n"
        + "/dev/disk7s1 on /Volumes/Backup (2) (xfs, mounted by phile) VM[cpus: 1, ram: 512 MiB]\n"
    let types = LinuxVolumeInfo.parseAnylinuxfsStatus(status)
    #expect(types["/Volumes/Backup (2)"] == "xfs")
    #expect(types["/Volumes/fedora"] == "btrfs")
    #expect(types["/Volumes/Data Disk"] == "ext4")
    #expect(LinuxVolumeInfo.badge(fsType: types["/Volumes/fedora"]) == "Btrfs")
    #expect(LinuxVolumeInfo.badge(fsType: "ext4") == "ext4")
    #expect(LinuxVolumeInfo.badge(fsType: "xfs") == "XFS")
    #expect(LinuxVolumeInfo.badge(fsType: nil) == "Linux")
    #expect(LinuxVolumeInfo.badge(fsType: "ntfs3") == nil)
}

@Test func linuxMountCommandShowsReadOnlyFlag() {
    #expect(NTFSManager.linuxMountCommand(anylinuxfsPath: "/opt/homebrew/bin/anylinuxfs", deviceNode: "/dev/disk5s3", readOnly: true)
        == "/opt/homebrew/bin/anylinuxfs mount -o ro /dev/disk5s3")
    #expect(NTFSManager.linuxMountCommand(anylinuxfsPath: "/opt/homebrew/bin/anylinuxfs", deviceNode: "/dev/disk5s3", readOnly: false)
        == "/opt/homebrew/bin/anylinuxfs mount /dev/disk5s3")
}

@Test func disconnectedLinuxDeviceIsRejectedBeforeMountDialogOrOsascript() async {
    let missingNode = "/dev/disk99s9"
    #expect(!NTFSManager.isDeviceNodeConnected(missingNode, existsCheck: { _ in false }))
    #expect(NTFSManager.isDeviceNodeConnected("/dev/disk5s3", existsCheck: { $0 == "/dev/disk5s3" }))
    #expect(!NTFSManager.isDeviceNodeConnected("/dev/disk5s3; rm -rf /", existsCheck: { _ in true }))

    let stale = ExternalLinuxPartition(deviceNode: missingNode, sizeLabel: "1 TB", name: "Linux · 1 TB (disk99s9)", sizeBytes: 1_000_000_000_000)

    // NTFSManager.mountLinuxPartition must fail immediately without prompting admin when device is gone
    do {
        _ = try await NTFSManager().mountLinuxPartition(stale, readOnly: true)
        Issue.record("Expected mountLinuxPartition to throw for disconnected device")
    } catch {
        #expect(error.localizedDescription.localizedCaseInsensitiveContains("no longer connected"))
    }
}

@MainActor
@Test func clickingDisconnectedLinuxPartitionDoesNotOpenMountPrompt() async {
    let stale = ExternalLinuxPartition(deviceNode: "/dev/disk99s9", sizeLabel: "1 TB", name: "Linux · 1 TB (disk99s9)", sizeBytes: 1_000_000_000_000)
    let vm = ExplorerViewModel(initialDir: FileManager.default.temporaryDirectory)
    vm.linuxPartitions = [stale]

    await vm.requestMountLinuxPartitionAndVerify(stale, isConnected: { _ in false })

    #expect(vm.linuxMountPrompt == nil)
    #expect(!vm.linuxPartitions.contains(stale))
    #expect(vm.toast?.text == "Drive is no longer connected")
}

/// Opt-in on a Mac with an anylinuxfs mount: `MX_QA_LINUX=/Volumes/fedora swift test --filter qaLinux`.
@Test func qaLinuxVolumeAsSeenBySidebar() async {
    guard let mount = ProcessInfo.processInfo.environment["MX_QA_LINUX"] else { return }
    let ntfs = NTFSManager()
    let types = await ntfs.anylinuxfsMountTypes()
    let drives = await FileSystemWorker().listVolumes(linuxFsTypes: types)
    guard let drive = drives.first(where: { $0.root.path == mount }) else {
        Issue.record("\(mount) not listed")
        return
    }
    print("QA-LINUX \(drive.name) badge=\(drive.badgeLabel) network=\(drive.isNetwork) source=\(drive.linuxSourceDevice ?? "-")")
    #expect(!drive.isNetwork)
    #expect(drive.badgeLabel != "Network")
    let mounted = Set(drives.compactMap(\.deviceNode) + drives.compactMap(\.linuxSourceDevice))
    let unmounted = await ntfs.listUnmountedLinuxPartitions(mountedDevices: mounted)
    print("QA-LINUX unmounted listed: \(unmounted.map(\.name))")
    #expect(!unmounted.contains { $0.deviceNode == drive.linuxSourceDevice })
}
