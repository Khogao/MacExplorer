import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - Native macOS Finder Context Actions

    public func openFile(_ url: URL, withApplication appURL: URL) {
        let cfg = NSWorkspace.OpenConfiguration()
        let appName = appURL.deletingPathExtension().lastPathComponent
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg) { [weak self] _, err in
            if let err {
                let errMsg = err.localizedDescription
                Task { @MainActor [weak self] in
                    self?.showToast("Cannot open with \(appName): \(errMsg)", isError: true)
                }
            }
        }
    }

    public func duplicateItems(_ paths: [URL]) {
        guard !paths.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var created = 0
            var lastErr: String? = nil
            for src in paths {
                let parent = src.deletingLastPathComponent()
                let stem = src.deletingPathExtension().lastPathComponent
                let ext = src.pathExtension
                var candidate = parent.appendingPathComponent(ext.isEmpty ? "\(stem) copy" : "\(stem) copy.\(ext)")
                var n = 2
                while fm.fileExists(atPath: candidate.path) {
                    let name = ext.isEmpty ? "\(stem) copy \(n)" : "\(stem) copy \(n).\(ext)"
                    candidate = parent.appendingPathComponent(name)
                    n += 1
                }
                do {
                    try fm.copyItem(at: src, to: candidate)
                    created += 1
                } catch {
                    lastErr = error.localizedDescription
                }
            }
            let count = created
            let err = lastErr
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let err, count == 0 {
                    self.showToast("Duplicate failed: \(err)", isError: true)
                } else {
                    self.showToast("Duplicated \(count) item(s)")
                    self.reload()
                }
            }
        }
    }

    public func compressItems(_ paths: [URL]) {
        guard let first = paths.first else { return }
        let parent = first.deletingLastPathComponent()
        let baseStem = paths.count == 1 ? first.deletingPathExtension().lastPathComponent : "Archive"
        Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var zipURL = parent.appendingPathComponent("\(baseStem).zip")
            var n = 2
            while fm.fileExists(atPath: zipURL.path) {
                zipURL = parent.appendingPathComponent("\(baseStem) \(n).zip")
                n += 1
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            if paths.count == 1 {
                proc.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, zipURL.path]
            } else {
                // Multi-file ZIP using /usr/bin/zip -r -q in parent directory ("--" blocks option injection via filenames starting with "-")
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                proc.currentDirectoryURL = parent
                proc.arguments = ["-r", "-q", zipURL.path, "--"] + paths.map(\.lastPathComponent)
            }
            let errPipe = Pipe()
            proc.standardError = errPipe
            do {
                try proc.run()
                // Drain stderr before waitUntilExit to prevent 64KB pipe-buffer deadlock
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                let ok = proc.terminationStatus == 0
                let errMsg = String(data: errData, encoding: .utf8) ?? ""
                let zipName = zipURL.lastPathComponent
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if ok {
                        self.showToast("Compressed to \(zipName)")
                        self.reload()
                    } else {
                        self.showToast("Compress failed: \(errMsg.trimmingCharacters(in: .whitespacesAndNewlines))", isError: true)
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Compress failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func createNewFile(stem: String = "Untitled", ext: String = "txt") {
        guard let dir = currentTab?.currentDir else { return }
        let stdDir = dir.standardizedFileURL
        let cleanStem = stem
        let cleanExt = ext
        Task.detached(priority: .userInitiated) { [weak self] in
            let createOperation: @Sendable () throws -> URL = {
                let fm = FileManager.default
                var target = stdDir.appendingPathComponent("\(cleanStem).\(cleanExt)")
                var n = 2
                while fm.fileExists(atPath: target.path) {
                    target = stdDir.appendingPathComponent("\(cleanStem) \(n).\(cleanExt)")
                    n += 1
                }
                try Data().write(to: target, options: .atomic)
                return target.standardizedFileURL
            }

            do {
                let created: URL
                if RemoteVolumeGuard.isNetworkFilesystem(at: stdDir) {
                    created = try await RemoteVolumeGuard.runOffPool(
                        timeoutSeconds: 8.0,
                        at: stdDir,
                        operation: createOperation
                    )
                } else {
                    created = try createOperation()
                }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.showToast("Created \(created.lastPathComponent)")
                    if self.currentTab?.currentDir.standardizedFileURL == stdDir {
                        self.navigate(to: stdDir, selectAfterLoad: created)
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Cannot create file: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func shareItems(_ paths: [URL]) {
        guard !paths.isEmpty, let win = NSApp.keyWindow, let contentView = win.contentView else { return }
        let picker = NSSharingServicePicker(items: paths)
        let mouseInWindow = win.mouseLocationOutsideOfEventStream
        let pt = contentView.convert(mouseInWindow, from: nil)
        let rect = NSRect(x: pt.x, y: pt.y, width: 1, height: 1)
        picker.show(relativeTo: rect, of: contentView, preferredEdge: .minY)
    }
}
