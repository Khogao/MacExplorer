import Testing
import Foundation
@testable import MacExplorer

/// Copying a symlink on the same APFS volume must copy the link, not clone the folder it points to.
@Test func apfsCloneCopiesSymlinkAsLinkNotItsTarget() async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("mx-clone-link-\(UUID().uuidString)")
    let real = root.appendingPathComponent("real")
    let dst = root.appendingPathComponent("dst")
    try fm.createDirectory(at: real, withIntermediateDirectories: true)
    try fm.createDirectory(at: dst, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try Data("payload".utf8).write(to: real.appendingPathComponent("inside.txt"))
    let link = root.appendingPathComponent("shortcut")
    try fm.createSymbolicLink(at: link, withDestinationURL: real)

    let summary = await TransferQueueEngine.execute(
        jobID: UUID(), mode: .copy, sources: [link], destDir: dst,
        controller: TransferJobController(), onProgress: { _ in }, onConflict: { _ in }
    )
    #expect(summary.completedCount == 1)
    let copied = dst.appendingPathComponent("shortcut")
    let vals = try copied.resourceValues(forKeys: [.isSymbolicLinkKey])
    #expect(vals.isSymbolicLink == true)
    #expect(try fm.destinationOfSymbolicLink(atPath: copied.path) == real.path)
}

@MainActor
@Test func previewTextSizeStepsByTenPercentAndStaysInRange() {
    #expect(ExplorerViewModel.steppedPreviewTextScale(1.0, by: 1) == 1.1)
    #expect(ExplorerViewModel.steppedPreviewTextScale(1.0, by: -1) == 0.9)
    #expect(ExplorerViewModel.steppedPreviewTextScale(2.95, by: 1) == 3.0)
    #expect(ExplorerViewModel.steppedPreviewTextScale(3.0, by: 1) == 3.0)
    #expect(ExplorerViewModel.steppedPreviewTextScale(0.7, by: -1) == 0.7)
}

/// Folder Diff badges use the spec wording; the older copy and identical items get no badge.
@Test func folderDiffBadgeLabelsFollowSpec() {
    #expect(DualPaneDiffBadge.label(for: .leftOnly, isLeftPane: true) == "Only Here")
    #expect(DualPaneDiffBadge.label(for: .leftOnly, isLeftPane: false) == nil)
    #expect(DualPaneDiffBadge.label(for: .rightOnly, isLeftPane: false) == "Only Here")
    #expect(DualPaneDiffBadge.label(for: .newerLeft, isLeftPane: true) == "Newer")
    #expect(DualPaneDiffBadge.label(for: .newerLeft, isLeftPane: false) == nil)
    #expect(DualPaneDiffBadge.label(for: .newerRight, isLeftPane: false) == "Newer")
    #expect(DualPaneDiffBadge.label(for: .sizeDiff, isLeftPane: true) == "Different Size")
    #expect(DualPaneDiffBadge.label(for: .identical, isLeftPane: true) == nil)
}

@Test func diskThumbnailCacheLoadsAndCachesRealAppBundleIcon() async {
    #expect(DiskThumbnailCache.supportsAppIcon(extLower: "app"))
    #expect(DiskThumbnailCache.supportsAppIcon(extLower: "prefpane"))
    #expect(!DiskThumbnailCache.supportsAppIcon(extLower: "png"))

    let systemApp = URL(fileURLWithPath: "/System/Applications/Calculator.app")
    guard FileManager.default.fileExists(atPath: systemApp.path) else { return }
    let icon = await DiskThumbnailCache.shared.loadAppIcon(for: systemApp)
    #expect(icon != nil)
    #expect((icon?.size.width ?? 0) > 0)
    #expect(DiskThumbnailCache.shared.cachedAppIcon(for: systemApp) != nil)
}

@Test func iconStyleAndSettingsCategoriesRoundTrip() {
    #expect(IconStyle(rawValue: "finder") == .nativeFinder)
    #expect(IconStyle(rawValue: "windows") == .windowsExplorer)
    #expect(Palette.forMode(.dark).iconStyle == .nativeFinder)
    #expect(Palette.forMode(.dark, iconStyle: .windowsExplorer).iconStyle == .windowsExplorer)
    #expect(SettingsCategory.allCases.count == 5)
    #expect(ActivePane.allCases.count == 4)
}
