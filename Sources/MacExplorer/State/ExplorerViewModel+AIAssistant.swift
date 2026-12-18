import Foundation
import SwiftUI
import AppKit
import AVFoundation

extension ExplorerViewModel {
    // MARK: - AI Assistant (Plan -> Preview Diff -> Apply -> Undo)

    public func openAIModal() {
        aiError = nil
        aiModalOpen = true
    }

    public func closeAIModal() {
        aiTask?.cancel()
        aiBusy = false
        aiModalOpen = false
    }

    public func saveAISettings() {
        AIConfigStore.save(aiConfig)
        AIKeychain.saveGeminiAPIKey(aiGeminiKeyDraft)
        aiSettingsOpen = false
        showToast("Saved AI settings (\(aiConfig.provider.shortLabel))")
    }

    public func requestAIPlan(preset: String? = nil) {
        if let preset {
            aiPrompt = preset
        }
        let instruction = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, let tab = currentTab else { return }

        aiTask?.cancel()
        aiBusy = true
        aiError = nil
        aiPlan = nil

        let assistant = aiAssistant
        let dir = tab.currentDir
        let entries = tab.filteredEntries
        let selectedFile = tab.focusedEntry?.path
        let config = aiConfig
        let apiKey = AIKeychain.loadGeminiAPIKey()

        aiTask = Task.detached(priority: .userInitiated) {
            do {
                let plan = try await assistant.generateFilePlan(
                    instruction: instruction,
                    baseDir: dir,
                    entries: entries,
                    selectedFile: selectedFile,
                    config: config,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.aiBusy = false
                    if let viewAction = plan.viewAction {
                        self.executeAIViewAction(viewAction)
                        self.aiModalOpen = false
                        self.aiPlan = nil
                    } else {
                        self.aiPlan = plan
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    self?.aiBusy = false
                    self?.aiError = error.localizedDescription
                }
            }
        }
    }

    public func executeAIViewAction(_ action: AIViewAction) {
        guard activeTabIndex < tabs.count else { return }
        switch action {
        case .filter(let term):
            setFilterText(term)
            showToast("Filtered by \"\(term)\"")
        case .sort(let key, let order):
            tabs[activeTabIndex].sortKey = key
            tabs[activeTabIndex].sortOrder = order
            tabs[activeTabIndex].rebuildView()
            showToast("Sorted by \(key.rawValue.capitalized) (\(order == .asc ? "Asc" : "Desc"))")
        case .selectMatching(let term):
            let lower = term.lowercased()
            let matched = tabs[activeTabIndex].filteredEntries.filter {
                $0.nameLower.contains(lower) || $0.extensionLower == lower
            }
            tabs[activeTabIndex].selectedPaths = Set(matched.map(\.path))
            showToast("Selected \(matched.count) item(s) matching \"\(term)\"")
        case .previewFile(let name):
            if let row = tabs[activeTabIndex].filteredEntries.firstIndex(where: { $0.name == name }) {
                selectRow(row)
                showPreviewPane = true
                syncPreviewWithFocus()
                showToast("Previewing \"\(name)\"")
            }
        case .searchFolder(let query):
            searchOverlayOpen = true
            searchMode = .currentFolder
            runGlobalSearch(query)
        case .searchContent(let query):
            searchOverlayOpen = true
            searchMode = .content
            runGlobalSearch(query)
        }
    }

    public func toggleAIPlannedOp(id: UUID) {
        guard var plan = aiPlan,
              let idx = plan.operations.firstIndex(where: { $0.id == id }),
              plan.operations[idx].isValid else { return }
        plan.operations[idx].enabled.toggle()
        aiPlan = plan
    }

    public func applyAIPlan() {
        guard let plan = aiPlan, plan.enabledValidCount > 0 else { return }
        aiBusy = true
        aiError = nil
        let assistant = aiAssistant

        Task.detached(priority: .userInitiated) {
            let result = await assistant.executePlan(plan)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.aiBusy = false

                // Sync any applied tags into UserStore so already-tagged files update immediately in UI
                if !result.taggedOps.isEmpty {
                    for (url, tag) in result.taggedOps {
                        try? self.userStore.setTags(paths: [url], tag: tag)
                    }
                    self.tagVersion &+= 1
                }

                // Always preserve undo steps for any operations that succeeded (even on partial mid-batch error)
                if !result.undoBatch.steps.isEmpty {
                    self.aiUndoStack.append(result.undoBatch)
                    if self.aiUndoStack.count > 20 {
                        self.aiUndoStack.removeFirst()
                    }
                }

                if let err = result.errorMessage {
                    self.aiError = "Execution stopped after \(result.appliedCount) change(s): \(err)"
                    if result.appliedCount > 0 {
                        self.reload()
                    }
                } else {
                    self.aiModalOpen = false
                    self.aiPlan = nil
                    let undoHint = result.undoBatch.steps.isEmpty ? "" : " — press ⌘Z to undo"
                    self.showToast("AI applied \(result.appliedCount) change(s)\(undoHint)")
                    self.reload()
                }
            }
        }
    }

    public func undoLastAIBatch() {
        guard let batch = aiUndoStack.popLast() else {
            showToast("Nothing to undo", isError: false)
            return
        }
        let assistant = aiAssistant
        Task.detached(priority: .userInitiated) {
            do {
                let count = try await assistant.undoBatch(batch)
                await MainActor.run { [weak self] in
                    self?.showToast("Undid \(count) AI change(s)")
                    self?.reload()
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Undo failed: \(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    public func summarizeCurrentPreview() {
        guard let url = previewTargetURL else { return }
        aiSummaryTask?.cancel()
        aiPreviewLoading = true
        aiPreviewSummary = nil

        let assistant = aiAssistant
        let config = aiConfig
        let apiKey = AIKeychain.loadGeminiAPIKey()

        aiSummaryTask = Task.detached(priority: .userInitiated) {
            do {
                let summary = try await assistant.summarizeFile(
                    url: url,
                    question: nil,
                    config: config,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.previewTargetURL == url else { return }
                    self.aiPreviewLoading = false
                    self.aiPreviewSummary = summary
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.previewTargetURL == url else { return }
                    self.aiPreviewLoading = false
                    self.aiPreviewSummary = "Error: \(error.localizedDescription)"
                }
            }
        }
    }
}
