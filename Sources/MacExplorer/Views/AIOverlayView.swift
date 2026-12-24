import SwiftUI

public struct AIOverlayView: View {
    @ObservedObject var vm: ExplorerViewModel
    @FocusState private var promptFocused: Bool

    public init(vm: ExplorerViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        ZStack(alignment: .top) {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { vm.closeAIModal() }

            VStack(alignment: .leading, spacing: 12) {
                // Header
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.accent)
                    Text("AI File Assistant")
                        .font(AppFonts.ui(12, weight: .semibold))
                        .foregroundStyle(p.accent)

                    Text(vm.aiConfig.provider.shortLabel)
                        .font(AppFonts.mono(10, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(p.bgCard))

                    if let dirName = vm.currentTab?.title {
                        Text("·  Folder: \(dirName)")
                            .font(AppFonts.ui(11))
                            .foregroundStyle(p.textMuted)
                            .lineLimit(1)
                    }

                    Spacer()

                    if !vm.aiUndoStack.isEmpty {
                        Button {
                            vm.undoLastAIBatch()
                        } label: {
                            Label("Undo ⌘Z", systemImage: "arrow.uturn.backward")
                                .font(AppFonts.ui(11, weight: .medium))
                                .foregroundStyle(p.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("Undo last AI batch (⌘Z)")
                        .accessibilityLabel("Undo last AI batch")
                    }

                    Button {
                        vm.aiSettingsOpen = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.textSecondary)
                            .padding(5)
                            .background(Circle().fill(p.bgCard))
                    }
                    .buttonStyle(.plain)
                    .help("AI Provider Settings")
                    .accessibilityLabel("AI Provider Settings")

                    Button {
                        vm.closeAIModal()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(p.textSecondary)
                            .padding(5)
                            .background(Circle().fill(p.bgCard))
                    }
                    .buttonStyle(.plain)
                    .help("Close AI Assistant (Esc)")
                    .accessibilityLabel("Close AI Assistant")
                }

                // Prompt bar
                HStack(spacing: 8) {
                    TextField(
                        "Ask about selected file or describe a folder action (e.g. Summarize this file, Organize by type…)",
                        text: $vm.aiPrompt
                    )
                    .textFieldStyle(.plain)
                    .font(AppFonts.ui(15))
                    .foregroundStyle(p.textPrimary)
                    .focused($promptFocused)
                    .onSubmit { vm.requestAIPlan() }

                    Button {
                        vm.requestAIPlan()
                    } label: {
                        if vm.aiBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Ask / Plan")
                                .font(AppFonts.ui(13, weight: .semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)
                    .disabled(vm.aiBusy || vm.aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCanvas))
                .overlay(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).stroke(p.borderControl, lineWidth: 1))

                // Quick presets
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        presetChip("Organize by type", prompt: "Organize all files in this folder into clean subfolders by category (Documents, Images, Archives, Code, Media, Other). Keep existing folders untouched.", palette: p)
                        presetChip("Clean filenames", prompt: "Rename files to clean kebab-case lowercase filenames without spaces while preserving extensions and numbers.", palette: p)
                        presetChip("Tag PDFs Blue", prompt: "Tag all PDF files in this folder with the Blue Finder tag.", palette: p)
                    }
                }

                if let err = vm.aiError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(p.warning)
                        Text(err)
                            .font(AppFonts.ui(11))
                            .foregroundStyle(p.textPrimary)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Settings") { vm.aiSettingsOpen = true }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCard))
                }

                // Answer and/or Preview Diff Table
                if let plan = vm.aiPlan {
                    Divider().overlay(p.border)

                    HStack {
                        Text(plan.summary)
                            .font(AppFonts.ui(13, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Spacer()
                        if !plan.operations.isEmpty {
                            Text("\(plan.enabledValidCount) of \(plan.operations.count) selected")
                                .font(AppFonts.mono(11))
                                .foregroundStyle(p.textMuted)
                        }
                    }

                    if let answer = plan.answer {
                        ScrollView(.vertical) {
                            Text(answer)
                                .font(AppFonts.ui(13))
                                .foregroundStyle(p.textPrimary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                        }
                        .frame(maxHeight: plan.operations.isEmpty ? 280 : 120)
                        .background(
                            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                .fill(p.bgCanvas.opacity(0.85))
                        )
                    }

                    if !plan.operations.isEmpty {
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 4) {
                                ForEach(plan.operations) { op in
                                    HStack(spacing: 10) {
                                        Button {
                                            vm.toggleAIPlannedOp(id: op.id)
                                        } label: {
                                            Image(systemName: op.enabled ? "checkmark.square.fill" : "square")
                                                .font(.system(size: 13))
                                                .foregroundStyle(op.isValid ? (op.enabled ? p.accent : p.textMuted) : p.danger)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(!op.isValid)
                                        .accessibilityLabel("Toggle planned operation")

                                        Text(op.kind.badge)
                                            .font(AppFonts.mono(10, weight: .bold))
                                            .foregroundStyle(opBadgeColor(op.kind, palette: p))
                                            .frame(minWidth: 52, alignment: .leading)
                                            .fixedSize(horizontal: true, vertical: false)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(opDescription(op))
                                                .font(AppFonts.mono(11))
                                                .foregroundStyle(op.isValid ? p.textPrimary : p.danger)
                                                .lineLimit(2)
                                            if let valErr = op.validationError {
                                                Text("Blocked: \(valErr)")
                                                    .font(AppFonts.ui(10))
                                                    .foregroundStyle(p.danger)
                                            } else if !op.reason.isEmpty {
                                                Text(op.reason)
                                                    .font(AppFonts.ui(10))
                                                    .foregroundStyle(p.textMuted)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                                            .fill(op.enabled ? p.bgCanvas.opacity(0.75) : p.bgCard.opacity(0.35))
                                    )
                                }
                            }
                        }
                        .frame(maxHeight: 260)
                    } else if plan.answer == nil {
                        Text("AI proposed no file changes for this instruction.")
                            .font(AppFonts.ui(13))
                            .foregroundStyle(p.textMuted)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack {
                        Text("Safe Sandbox: grounded to existing files · Trash only · Undoable via ⌘Z")
                            .font(AppFonts.ui(10))
                            .foregroundStyle(p.textMuted)
                        Spacer()
                        if plan.operations.isEmpty {
                            Button("Done") { vm.closeAIModal() }
                                .buttonStyle(.borderedProminent)
                                .tint(p.accent)
                        } else {
                            Button("Cancel") { vm.closeAIModal() }
                            Button("Apply \(plan.enabledValidCount) Change(s)") {
                                vm.applyAIPlan()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(p.accent)
                            .disabled(vm.aiBusy || plan.enabledValidCount == 0)
                        }
                    }
                } else if !vm.aiBusy && vm.aiError == nil {
                    Text("AI always previews a diff before touching any files. Permanent deletion is disabled by design.")
                        .font(AppFonts.ui(11))
                        .foregroundStyle(p.textMuted)
                        .padding(.top, 2)
                }
            }
            .padding(16)
            .frame(maxWidth: 720)
            .liquidGlassRounded(AppRadius.modal, interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
            .padding(.horizontal, 24)
            .padding(.top, 52)
            .onAppear { promptFocused = true }
        }
    }

    private func presetChip(_ title: String, prompt: String, palette p: Palette) -> some View {
        Button {
            vm.requestAIPlan(preset: prompt)
        } label: {
            Text(title)
                .font(AppFonts.ui(11, weight: .medium))
                .foregroundStyle(p.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .liquidGlassCapsule(interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func opBadgeColor(_ kind: AIOpKind, palette p: Palette) -> Color {
        switch kind {
        case .mkdir: return p.document
        case .copy: return p.success
        case .rename: return p.accent
        case .move: return p.code
        case .tag: return p.markdown
        case .trash: return p.danger
        }
    }

    private func opDescription(_ op: AIPlannedOp) -> String {
        switch op.kind {
        case .mkdir: return "+ \(op.destRel.isEmpty ? op.sourceRel : op.destRel)/"
        case .copy: return "Copy: \(op.sourceRel)  →  \(op.destRel)"
        case .rename, .move: return "\(op.sourceRel)  →  \(op.destRel)"
        case .trash: return "Trash: \(op.sourceRel)"
        case .tag: return "\(op.sourceRel)  [Tag: \(op.tagName ?? "")]"
        }
    }
}

public struct AISettingsModalView: View {
    @ObservedObject var vm: ExplorerViewModel

    public var body: some View {
        let p = vm.palette
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { vm.aiSettingsOpen = false }

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "sparkles")
                        .foregroundStyle(p.accent)
                    Text("AI Provider Settings")
                        .font(AppFonts.ui(15, weight: .bold))
                        .foregroundStyle(p.textPrimary)
                    Spacer()
                    Button { vm.aiSettingsOpen = false } label: {
                        Image(systemName: "xmark").foregroundStyle(p.textMuted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close AI Settings")
                }

                Divider().overlay(p.border)

                Picker("Provider", selection: $vm.aiConfig.provider) {
                    ForEach(AIProvider.allCases, id: \.self) { provider in
                        Text(provider.label).tag(provider)
                    }
                }
                .pickerStyle(.segmented)

                switch vm.aiConfig.provider {
                case .appleIntelligence:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("On-Device Apple Intelligence (FoundationModels)")
                            .font(AppFonts.ui(13, weight: .semibold))
                            .foregroundStyle(p.textPrimary)
                        Text("Runs 100% locally on Apple Silicon Neural Engine — free, private, zero API key needed. Requires Apple Intelligence enabled in System Settings.")
                            .font(AppFonts.ui(11))
                            .foregroundStyle(p.textSecondary)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous).fill(p.bgCard))

                case .gemini:
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Gemini API Key (stored in macOS Keychain)")
                            .font(AppFonts.ui(11, weight: .semibold))
                            .foregroundStyle(p.textSecondary)
                        SecureField("AIza… (or uses GEMINI_API_KEY env)", text: $vm.aiGeminiKeyDraft)
                            .textFieldStyle(.roundedBorder)

                        Text("Gemini Model")
                            .font(AppFonts.ui(11, weight: .semibold))
                            .foregroundStyle(p.textSecondary)
                        TextField("gemini-2.5-flash", text: $vm.aiConfig.geminiModel)
                            .textFieldStyle(.roundedBorder)
                    }

                case .localOpenAI:
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Local OpenAI-Compatible Endpoint (Ollama / LM Studio / MLX)")
                                .font(AppFonts.ui(11, weight: .semibold))
                                .foregroundStyle(p.textSecondary)
                            Spacer()
                            Button {
                                vm.detectLocalAIModels()
                            } label: {
                                Label(vm.detectingLocalAI ? "Scanning…" : "Detect Local", systemImage: "antenna.radiowaves.left.and.right")
                                    .font(AppFonts.ui(10.5, weight: .semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(vm.detectingLocalAI)
                        }
                        TextField("http://127.0.0.1:11434/v1/chat/completions", text: $vm.aiConfig.localEndpoint)
                            .textFieldStyle(.roundedBorder)

                        Text("Model Name")
                            .font(AppFonts.ui(11, weight: .semibold))
                            .foregroundStyle(p.textSecondary)
                        TextField("qwen3", text: $vm.aiConfig.localModel)
                            .textFieldStyle(.roundedBorder)

                        Text("Local Runtime Presets")
                            .font(AppFonts.ui(10, weight: .semibold))
                            .foregroundStyle(p.textMuted)
                        HStack(spacing: 6) {
                            endpointPresetChip("Ollama", endpoint: "http://127.0.0.1:11434/v1/chat/completions", model: "qwen3", palette: p)
                            endpointPresetChip("LM Studio", endpoint: "http://127.0.0.1:1234/v1/chat/completions", model: "local-model", palette: p)
                            endpointPresetChip("llama.cpp / MLX", endpoint: "http://127.0.0.1:8080/v1/chat/completions", model: "qwen3", palette: p)
                        }

                        if !vm.discoveredLocalModels.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(vm.discoveredLocalModels) { found in
                                        Button {
                                            vm.aiConfig.localEndpoint = found.endpoint
                                            vm.aiConfig.localModel = found.model
                                        } label: {
                                            Text("\(found.runtimeLabel): \(found.model)")
                                                .font(AppFonts.mono(10))
                                                .foregroundStyle(p.textPrimary)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(Capsule().fill(p.bgCard))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button("Cancel") { vm.aiSettingsOpen = false }
                    Button("Save") { vm.saveAISettings() }
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)
                }
            }
            .padding(18)
            .frame(width: 460)
            .liquidGlassRounded(AppRadius.modal, interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 24, y: 12)
        }
    }

    private func endpointPresetChip(_ title: String, endpoint: String, model: String, palette p: Palette) -> some View {
        Button {
            vm.aiConfig.localEndpoint = endpoint
            vm.aiConfig.localModel = model
        } label: {
            Text(title)
                .font(AppFonts.mono(10))
                .foregroundStyle(p.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(p.bgCard))
        }
        .buttonStyle(.plain)
    }
}
