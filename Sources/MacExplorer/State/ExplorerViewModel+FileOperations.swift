import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - File Operations

    public func openNewFolderModal() {
        newFolderDraft = "New Folder"
        newFolderModalOpen = true
    }

    public func commitNewFolder() {
        guard let dir = currentTab?.currentDir else { return }
        let name = newFolderDraft
        newFolderModalOpen = false
        let worker = fsWorker
        Task.detached {
            do {
                let created = try await worker.createFolder(named: name, in: dir)
                await MainActor.run { [weak self] in
                    self?.showToast("Created folder '\(created.lastPathComponent)'")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Cannot create folder: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func startRename(for url: URL? = nil) {
        guard let target = url ?? currentTab?.focusedEntry?.path else { return }
        renameState = RenameState(target: target, draft: target.lastPathComponent)
    }

    public func commitRename() {
        guard let state = renameState else { return }
        renameState = nil
        let originalURL = state.target.standardizedFileURL
        let draftName = state.draft
        let worker = fsWorker
        Task.detached {
            do {
                let renamed = try await worker.rename(from: originalURL, to: draftName)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if renamed != originalURL {
                        self.pushUndoBatch(AIUndoBatch(
                            summary: "Rename '\(originalURL.lastPathComponent)'",
                            steps: [.moveBack(from: renamed, to: originalURL)]
                        ))
                    }
                    self.showToast("Renamed to '\(renamed.lastPathComponent)' (⌘Z to undo)")
                    self.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Rename failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func cancelRename() {
        renameState = nil
    }

    public func copySelection(paths: [URL]? = nil) {
        let targets = paths ?? selectedPathsList()
        guard !targets.isEmpty else { return }
        clipboard = ClipboardState(mode: .copy, paths: targets)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(targets as [NSURL])
        showToast("Copied \(targets.count) item(s)")
    }

    public func cutSelection(paths: [URL]? = nil) {
        let targets = paths ?? selectedPathsList()
        guard !targets.isEmpty else { return }
        clipboard = ClipboardState(mode: .cut, paths: targets)
        showToast("Cut \(targets.count) item(s)")
    }

    public func pasteHere() {
        guard let dest = currentTab?.currentDir else { return }
        if clipboard != nil {
            pasteInto(dest)
            return
        }
        // If no internal file clipboard, paste system clipboard image or text directly as a new file!
        pasteSystemClipboardAsFile(into: dest)
    }

    public func pasteSystemClipboardAsFile(into dest: URL) {
        let pb = NSPasteboard.general
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let stamp = fmt.string(from: Date())
        let stdDest = dest.standardizedFileURL

        let payloadData: Data
        let baseName: String
        let ext: String
        let kindLabel: String

        // 1. Check for image on clipboard
        if let img = NSImage(pasteboard: pb),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            payloadData = pngData
            baseName = "Pasted Image \(stamp)"
            ext = "png"
            kindLabel = "image"
        } else if let text = pb.string(forType: .string),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // 2. Check for plain text on clipboard
            payloadData = Data(text.utf8)
            baseName = "Pasted Text \(stamp)"
            ext = "txt"
            kindLabel = "text"
        } else {
            showToast("Clipboard is empty")
            return
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            let writeOperation: @Sendable () throws -> URL = {
                let fm = FileManager.default
                var target = stdDest.appendingPathComponent("\(baseName).\(ext)")
                var n = 2
                while fm.fileExists(atPath: target.path) {
                    target = stdDest.appendingPathComponent("\(baseName) (\(n)).\(ext)")
                    n += 1
                }
                try payloadData.write(to: target, options: .atomic)
                return target.standardizedFileURL
            }

            do {
                let createdURL: URL
                if RemoteVolumeGuard.isNetworkFilesystem(at: stdDest) {
                    createdURL = try await RemoteVolumeGuard.runOffPool(
                        timeoutSeconds: 8.0,
                        at: stdDest,
                        operation: writeOperation
                    )
                } else {
                    createdURL = try writeOperation()
                }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.showToast("Saved clipboard \(kindLabel) as \(createdURL.lastPathComponent)")
                    if self.currentTab?.currentDir.standardizedFileURL == stdDest {
                        self.navigate(to: stdDest, selectAfterLoad: createdURL)
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Cannot save clipboard \(kindLabel): \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func pasteInto(_ dest: URL) {
        guard let clip = clipboard else { return }
        enqueueTransfer(
            mode: clip.mode,
            sources: clip.paths,
            destDir: dest,
            clearClipboardOnSuccess: clip.mode == .cut,
            reloadSecondary: showSplitPane && dest.standardizedFileURL == secondaryDir.standardizedFileURL
        )
    }

    public func enqueueTransfer(
        mode: ClipboardMode,
        sources: [URL],
        destDir: URL,
        clearClipboardOnSuccess: Bool = false,
        reloadSecondary: Bool = false
    ) {
        guard !sources.isEmpty else { return }
        let jobID = UUID()
        let controller = TransferJobController()
        transferControllers[jobID] = controller
        let stdDest = destDir.standardizedFileURL

        Task.detached(priority: .userInitiated) {
            let summary = await TransferQueueEngine.execute(
                jobID: jobID,
                mode: mode,
                sources: sources,
                destDir: stdDest,
                controller: controller,
                onProgress: { updatedState in
                    Task { @MainActor in
                        guard self.transferControllers[jobID] != nil else { return }
                        if let idx = self.transferJobs.firstIndex(where: { $0.id == jobID }) {
                            self.transferJobs[idx] = updatedState
                        } else if !updatedState.isFinished {
                            self.transferJobs.append(updatedState)
                        }
                    }
                },
                onConflict: { prompt in
                    Task { @MainActor in
                        guard self.transferControllers[jobID] != nil else { return }
                        if self.activeTransferConflict == nil {
                            self.activeTransferConflict = prompt
                        } else {
                            self.pendingTransferConflicts.append(prompt)
                        }
                    }
                }
            )

            await MainActor.run {
                self.transferControllers.removeValue(forKey: jobID)
                self.transferJobs.removeAll { $0.id == jobID }
                self.pendingTransferConflicts.removeAll { $0.jobID == jobID }
                if self.activeTransferConflict?.jobID == jobID {
                    self.activeTransferConflict = nil
                    self.dequeueNextTransferConflict()
                }

                if clearClipboardOnSuccess && summary.completedCount > 0 && !summary.wasCancelled {
                    self.clipboard = nil
                }
                if !summary.movedPairs.isEmpty {
                    let steps = summary.movedPairs.reversed().map { AIUndoStep.moveBack(from: $0.to, to: $0.from) }
                    self.pushUndoBatch(AIUndoBatch(summary: "Move \(summary.movedPairs.count) item(s)", steps: steps))
                }

                if summary.wasCancelled {
                    self.showToast("Transfer cancelled (\(summary.completedCount) completed)")
                } else if let err = summary.errorMessage, summary.completedCount == 0 {
                    self.showToast("Transfer failed: \(err)", isError: true)
                } else {
                    let verb = mode == .copy ? "Copied" : "Moved"
                    let skipNote = summary.skippedCount > 0 ? " (\(summary.skippedCount) skipped)" : ""
                    let undoNote = summary.movedPairs.isEmpty ? "" : " (⌘Z to undo)"
                    self.showToast("\(verb) \(summary.completedCount) item(s) to \(stdDest.lastPathComponent)\(skipNote)\(undoNote)")
                }

                self.reload()
                if reloadSecondary && self.showSplitPane {
                    self.loadSecondaryDirectory(self.secondaryDir)
                }
            }
        }
    }

    public func togglePauseTransfer(jobID: UUID) {
        guard let controller = transferControllers[jobID] else { return }
        let paused = controller.togglePause()
        if let idx = transferJobs.firstIndex(where: { $0.id == jobID }) {
            transferJobs[idx].isPaused = paused
        }
    }

    public func cancelTransfer(jobID: UUID) {
        transferControllers[jobID]?.cancel()
        pendingTransferConflicts.removeAll { $0.jobID == jobID }
        if activeTransferConflict?.jobID == jobID {
            activeTransferConflict = nil
            dequeueNextTransferConflict()
        }
    }

    public func resolveTransferConflict(choice: TransferConflictChoice, applyToAll: Bool) {
        guard let prompt = activeTransferConflict else { return }
        activeTransferConflict = nil
        transferControllers[prompt.jobID]?.resolveConflict(
            TransferConflictDecision(choice: choice, applyToAll: applyToAll)
        )
        dequeueNextTransferConflict()
    }

    func dequeueNextTransferConflict() {
        guard activeTransferConflict == nil else { return }
        while !pendingTransferConflicts.isEmpty {
            let next = pendingTransferConflicts.removeFirst()
            if transferControllers[next.jobID] != nil {
                activeTransferConflict = next
                return
            }
        }
    }

    public func dropMove(urls: [URL], into destDir: URL) {
        let stdDest = destDir.standardizedFileURL
        let validSources = urls.map(\.standardizedFileURL).filter { src in
            src != stdDest && src.deletingLastPathComponent() != stdDest && !stdDest.path.hasPrefix(src.path + "/")
        }
        guard !validSources.isEmpty else { return }
        enqueueTransfer(
            mode: .cut,
            sources: validSources,
            destDir: stdDest,
            clearClipboardOnSuccess: false,
            reloadSecondary: showSplitPane && stdDest == secondaryDir.standardizedFileURL
        )
    }

    public func pushUndoBatch(_ batch: AIUndoBatch) {
        guard !batch.steps.isEmpty else { return }
        aiUndoStack.append(batch)
        if aiUndoStack.count > 30 {
            aiUndoStack.removeFirst()
        }
    }

    public func trashSelection(paths: [URL]? = nil) {
        let targets = paths ?? selectedPathsList()
        guard !targets.isEmpty else { return }
        let worker = fsWorker
        Task.detached {
            do {
                let count = try await worker.trashItems(targets)
                await MainActor.run { [weak self] in
                    self?.showToast("Moved \(count) item(s) to Trash")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Trash failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func requestPermanentDelete(paths: [URL]? = nil) {
        let targets = paths ?? selectedPathsList()
        guard !targets.isEmpty else { return }
        confirmPermDeletePaths = targets
    }

    public func confirmPermanentDelete() {
        guard let targets = confirmPermDeletePaths else { return }
        confirmPermDeletePaths = nil
        let worker = fsWorker
        Task.detached {
            do {
                let count = try await worker.permanentlyDelete(targets)
                await MainActor.run { [weak self] in
                    self?.showToast("Permanently deleted \(count) item(s)")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Delete failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func showProperties(for url: URL) {
        propertiesSHA256 = nil
        propertiesSHA256Loading = false
        let worker = fsWorker
        Task.detached {
            do {
                let props = try await worker.getProperties(for: url)
                await MainActor.run { [weak self] in
                    self?.propertiesModal = props
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Cannot read properties: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }
}
