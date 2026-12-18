import SwiftUI

// MARK: - 1. Floating Transfer Queue HUD (Bottom-Right)

@MainActor
public struct TransferQueueHUDView: View {
    @ObservedObject var vm: ExplorerViewModel

    public init(vm: ExplorerViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(vm.transferJobs) { job in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: job.mode == .copy ? "doc.on.doc.fill" : "arrow.right.doc.on.clipboard")
                            .font(.system(size: 12))
                            .foregroundStyle(job.isPaused ? p.warning : p.accent)

                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(job.mode == .copy ? "Copying" : "Moving") to \(job.destFolderName)")
                                .font(AppFonts.ui(12, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(job.currentFileName)
                                .font(AppFonts.mono(10.5))
                                .foregroundStyle(p.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: 4)

                        Button {
                            vm.togglePauseTransfer(jobID: job.id)
                        } label: {
                            Image(systemName: job.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                                .frame(width: 24, height: 22)
                                .background(Circle().fill(p.bgCard))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(job.isPaused ? "Resume transfer" : "Pause transfer")
                        .accessibilityLabel(job.isPaused ? "Resume transfer" : "Pause transfer")

                        Button {
                            vm.cancelTransfer(jobID: job.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(p.danger)
                                .frame(width: 24, height: 22)
                                .background(Circle().fill(p.bgCard))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Cancel transfer")
                        .accessibilityLabel("Cancel transfer")
                    }

                    ProgressView(value: job.fraction)
                        .progressViewStyle(.linear)
                        .tint(job.isPaused ? p.warning : p.accent)

                    HStack(spacing: 8) {
                        Text("\(formatSize(job.copiedBytes)) / \(formatSize(job.totalBytes))")
                            .font(AppFonts.mono(10))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Spacer(minLength: 4)

                        Text(job.speedLabel)
                            .font(AppFonts.mono(10, weight: .semibold))
                            .foregroundStyle(job.isPaused ? p.warning : p.accent)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        if !job.etaLabel.isEmpty {
                            Text("· \(job.etaLabel)")
                                .font(AppFonts.mono(10))
                                .foregroundStyle(p.textMuted)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
                .padding(12)
                .frame(width: 340)
                .liquidGlassRounded(AppRadius.card, interactive: false)
                .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
            }
        }
    }
}

// MARK: - 2. File Conflict Resolution Modal (Keep Both / Replace / Skip)

private final class ConflictApplyAllBox: ObservableObject {
    @Published var applyToAll: Bool = false
}

@MainActor
public struct TransferConflictModalView: View {
    @ObservedObject var vm: ExplorerViewModel
    let prompt: TransferConflictPrompt

    @StateObject private var box = ConflictApplyAllBox()

    public init(vm: ExplorerViewModel, prompt: TransferConflictPrompt) {
        self.vm = vm
        self.prompt = prompt
    }

    public var body: some View {
        let p = vm.palette
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(p.warning)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Item Already Exists")
                            .font(AppFonts.ui(15, weight: .bold))
                            .foregroundStyle(p.textPrimary)
                        Text("\"\(prompt.destURL.lastPathComponent)\" already exists in \(prompt.destURL.deletingLastPathComponent().lastPathComponent).")
                            .font(AppFonts.ui(12))
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(2)
                    }
                }

                Divider().overlay(p.border)

                HStack(spacing: 12) {
                    comparisonCard(
                        title: "NEW (SOURCE)",
                        size: prompt.sourceSize,
                        modified: prompt.sourceModified,
                        accent: p.accent,
                        palette: p
                    )
                    comparisonCard(
                        title: "EXISTING (DESTINATION)",
                        size: prompt.destSize,
                        modified: prompt.destModified,
                        accent: p.textSecondary,
                        palette: p
                    )
                }

                if prompt.remainingCount > 0 {
                    Toggle("Apply to all remaining conflicts (\(prompt.remainingCount) more)", isOn: $box.applyToAll)
                        .font(AppFonts.ui(12))
                        .foregroundStyle(p.textPrimary)
                }

                HStack(spacing: 8) {
                    Button("Skip") {
                        vm.resolveTransferConflict(choice: .skip, applyToAll: box.applyToAll)
                    }
                    .keyboardShortcut(.cancelAction)

                    Spacer()

                    Button("Keep Both") {
                        vm.resolveTransferConflict(choice: .keepBoth, applyToAll: box.applyToAll)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)

                    Button("Replace", role: .destructive) {
                        vm.resolveTransferConflict(choice: .replace, applyToAll: box.applyToAll)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(18)
            .frame(minWidth: 440, maxWidth: 500)
            .liquidGlassRounded(AppRadius.modal, interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 28, y: 14)
            .padding(.horizontal, 24)
        }
    }

    private func comparisonCard(
        title: String,
        size: UInt64,
        modified: Date?,
        accent: Color,
        palette p: Palette
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(AppFonts.ui(10, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(accent)
            Text(formatSize(size))
                .font(AppFonts.mono(12.5, weight: .semibold))
                .foregroundStyle(p.textPrimary)
            Text(formatDate(modified))
                .font(AppFonts.mono(10.5))
                .foregroundStyle(p.textMuted)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                .fill(p.bgCard.opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppRadius.control, style: .continuous)
                .stroke(p.border.opacity(0.7), lineWidth: 1)
        )
    }
}
