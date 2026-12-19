import Foundation
import Testing
@testable import MacExplorer

@Test func iCloudDriveBreadcrumbsAndTabRootHideMobileDocuments() {
    let home = URL(fileURLWithPath: "/Users/testuser")
    let cloudRoot = PowerToolsEngine.iCloudDriveURL(home: home)
    #expect(cloudRoot.path == "/Users/testuser/Library/Mobile Documents/com~apple~CloudDocs")

    // Breadcrumbs at iCloud Drive root and nested folder must start at "iCloud Drive"
    // and never expose "Library" or "Mobile Documents".
    let rootSegs = breadcrumbSegments(for: cloudRoot, home: home)
    #expect(rootSegs.count == 1)
    #expect(rootSegs[0].0 == "iCloud Drive")
    #expect(rootSegs[0].1.path == cloudRoot.path)

    let docsURL = cloudRoot.appendingPathComponent("Documents/Reports")
    let nestedSegs = breadcrumbSegments(for: docsURL, home: home)
    #expect(nestedSegs.map(\.0) == ["iCloud Drive", "Documents", "Reports"])
    #expect(!nestedSegs.map(\.0).contains("Mobile Documents"))
    #expect(!nestedSegs.map(\.0).contains("Library"))

    // Tab title shows "iCloud Drive" and cannot go up into Mobile Documents.
    let realCloudRoot = PowerToolsEngine.iCloudDriveURL()
    let tab = TabState(id: 1, initialDir: realCloudRoot)
    #expect(tab.title == "iCloud Drive")
    #expect(!tab.canGoUp)
}

@Test func iCloudSystemContainerFilterHidesAppContainersAndKeepsUserFolders() async throws {
    // Recognise Apple & third-party iCloud ubiquity container names
    #expect(PowerToolsEngine.isICloudContainerDirectoryName("com.apple.Preview"))
    #expect(PowerToolsEngine.isICloudContainerDirectoryName("com~apple~Pages"))
    #expect(PowerToolsEngine.isICloudContainerDirectoryName("com~apple~CloudDocs"))
    #expect(PowerToolsEngine.isICloudContainerDirectoryName("iCloud~com~adobe~Adobe-Reader"))
    #expect(PowerToolsEngine.isICloudContainerDirectoryName("57T9237FN3~net~whatsapp~WhatsApp"))
    #expect(PowerToolsEngine.isICloudContainerDirectoryName("F6266T9T75~com~apple~iMovie"))

    // Regular user folders (including Vietnamese names and dots) must NOT be hidden
    #expect(!PowerToolsEngine.isICloudContainerDirectoryName("Desktop"))
    #expect(!PowerToolsEngine.isICloudContainerDirectoryName("Documents"))
    #expect(!PowerToolsEngine.isICloudContainerDirectoryName("Downloads"))
    #expect(!PowerToolsEngine.isICloudContainerDirectoryName("Dự án 2026"))
    #expect(!PowerToolsEngine.isICloudContainerDirectoryName("v1.2.3 Release"))

    // Verify FileSystemWorker.listDirectory hides system containers inside Mobile Documents / CloudDocs
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("mx-icloud-\(UUID().uuidString)")
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }

    for dir in ["Documents", "Desktop", "com.apple.TextEdit", "com~apple~Keynote", "iCloud~com~example~app"] {
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent(dir), withIntermediateDirectories: true)
    }

    let entries = try await FileSystemWorker().listDirectory(at: tmp)
    let visibleNames = Set(entries.filter { !$0.isHidden }.map(\.name))
    #expect(visibleNames == Set(["Documents", "Desktop"]))
}

@MainActor
@Test func folderTreeRootsAtICloudDriveInsteadOfHome() {
    let cloudRoot = PowerToolsEngine.iCloudDriveURL()
    let vm = ExplorerViewModel(initialDir: FileManager.default.temporaryDirectory)
    #expect(vm.treeRootURL(for: cloudRoot).path == cloudRoot.path)
    #expect(vm.treeRootURL(for: cloudRoot.appendingPathComponent("Documents/Work")).path == cloudRoot.path)
}
