import SwiftUI
import AppKit
import AVKit

extension PreviewPaneView {
    @ViewBuilder
    func csvPreview(headers: [String], rows: [[String]], rawLines: [String], truncated: Bool, fileSize: UInt64, palette p: Palette) -> some View {
        if vm.previewShowSource {
            codeScrollView(language: "CSV", lines: rawLines, truncated: truncated, fileSize: fileSize, palette: p)
        } else {
            let z = vm.previewTextScale
            let cellFont = max(8.0, min(33.0, 11.0 * z))
            let colW = max(90.0, min(420.0, 130.0 * z))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Table Preview")
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.code)
                    Text("· \(rows.count) rows · \(headers.count) cols · \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    zoomPill(palette: p)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                GeometryReader { geo in
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            if !headers.isEmpty {
                                HStack(spacing: 1) {
                                    ForEach(Array(headers.enumerated()), id: \.offset) { _, h in
                                        Text(h)
                                            .font(.system(size: cellFont, weight: .semibold))
                                            .foregroundStyle(p.textPrimary)
                                            .frame(width: colW, alignment: .leading)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(p.bgToolbar)
                                    }
                                }
                            }
                            ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, cols in
                                HStack(spacing: 1) {
                                    ForEach(0..<max(headers.count, cols.count), id: \.self) { cIdx in
                                        Text(cIdx < cols.count ? cols[cIdx] : "")
                                            .font(.system(size: cellFont, design: .monospaced))
                                            .foregroundStyle(p.textSecondary)
                                            .lineLimit(1)
                                            .frame(width: colW, alignment: .leading)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(rIdx % 2 == 0 ? p.bgCanvas : p.bgCard.opacity(0.4))
                                    }
                                }
                            }
                        }
                        .padding(8)
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                    }
                }
            }
        }
    }

    @ViewBuilder
    func jsonTreePreview(nodes: [JSONTreeNode], rawLines: [String], truncated: Bool, fileSize: UInt64, palette p: Palette) -> some View {
        if vm.previewShowSource {
            codeScrollView(language: "JSON", lines: rawLines, truncated: truncated, fileSize: fileSize, palette: p)
        } else {
            let treeFont = max(8.0, min(33.0, 11.0 * vm.previewTextScale))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("JSON Tree")
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.code)
                    Text("· \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    Spacer()
                    zoomPill(palette: p)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                List(nodes, children: \.children) { node in
                    HStack(spacing: 6) {
                        Text(node.key)
                            .font(.system(size: treeFont, weight: .semibold, design: .monospaced))
                            .foregroundStyle(p.textPrimary)
                        Text(node.valueSummary)
                            .font(.system(size: treeFont, design: .monospaced))
                            .foregroundStyle(jsonColor(node.leafKind, palette: p))
                            .lineLimit(1)
                            .textSelection(.enabled)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    func markdownPreview(raw: String, truncated: Bool, fileSize: UInt64, palette p: Palette) -> some View {
        if vm.previewShowSource {
            codeScrollView(language: "Markdown", lines: raw.components(separatedBy: .newlines), truncated: truncated, fileSize: fileSize, palette: p)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Markdown")
                        .font(AppFonts.mono(10.5, weight: .semibold))
                        .foregroundStyle(p.markdown)
                    Text("· \(formatSize(fileSize))")
                        .font(AppFonts.mono(10.5))
                        .foregroundStyle(p.textMuted)
                    if truncated {
                        Text("(truncated)")
                            .font(AppFonts.ui(10.5))
                            .foregroundStyle(p.warning)
                    }
                    Spacer()
                    zoomPill(palette: p)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.bgCard.opacity(0.6))

                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(raw.components(separatedBy: .newlines).prefix(1500).enumerated()), id: \.offset) { _, line in
                            markdownLineView(line, zoom: vm.previewTextScale, palette: p)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .textSelection(.enabled)
                }
            }
        }
    }

    func jsonColor(_ kind: JSONLeafKind, palette p: Palette) -> Color {
        switch kind {
        case .string: return p.document
        case .number: return p.accent
        case .bool: return p.markdown
        case .null: return p.textMuted
        case .container: return p.textSecondary
        }
    }

    func codeScrollView(language: String, lines: [String], truncated: Bool, fileSize: UInt64, palette p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language)
                    .font(AppFonts.mono(10.5, weight: .semibold))
                    .foregroundStyle(p.code)
                Text("· \(lines.count) lines · \(formatSize(fileSize))")
                    .font(AppFonts.mono(10.5))
                    .foregroundStyle(p.textMuted)
                if truncated {
                    Text("(truncated at 512 KB)")
                        .font(AppFonts.ui(10.5))
                        .foregroundStyle(p.warning)
                }
                Spacer()
                zoomPill(palette: p)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(p.bgCard.opacity(0.6))

            let scaledCodeSize = max(8.0, min(35.0, 11.5 * vm.previewTextScale))
            let gutterW = max(36.0, ceil(scaledCodeSize * 3.2))
            let visibleLines = Array(lines.prefix(2000).enumerated())
            GeometryReader { geo in
                ScrollView([.vertical, .horizontal]) {
                    Group {
                        if visibleLines.count <= 400 {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(visibleLines, id: \.offset) { idx, line in
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("\(idx + 1)")
                                            .font(Font.system(size: scaledCodeSize, design: .monospaced).monospacedDigit())
                                            .foregroundStyle(p.textMuted.opacity(0.55))
                                            .frame(width: gutterW, alignment: .trailing)
                                        Text(SyntaxHighlighter.highlight(line: line, palette: p))
                                            .font(Font.system(size: scaledCodeSize, design: .monospaced))
                                            .fixedSize(horizontal: true, vertical: false)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        } else {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(visibleLines, id: \.offset) { idx, line in
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("\(idx + 1)")
                                            .font(Font.system(size: scaledCodeSize, design: .monospaced).monospacedDigit())
                                            .foregroundStyle(p.textMuted.opacity(0.55))
                                            .frame(width: gutterW, alignment: .trailing)
                                        Text(SyntaxHighlighter.highlight(line: line, palette: p))
                                            .font(Font.system(size: scaledCodeSize, design: .monospaced))
                                            .fixedSize(horizontal: true, vertical: false)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                    .padding(10)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)
                }
            }
        }
    }

    @ViewBuilder
    func markdownLineView(_ line: String, zoom: CGFloat, palette p: Palette) -> some View {
        let z = max(0.7, min(3.0, zoom))
        if line.hasPrefix("### ") {
            Text(line.dropFirst(4))
                .font(.system(size: 13.5 * z, weight: .bold))
                .foregroundStyle(p.textPrimary)
                .padding(.top, 4)
        } else if line.hasPrefix("## ") {
            Text(line.dropFirst(3))
                .font(.system(size: 15.0 * z, weight: .bold))
                .foregroundStyle(p.accent)
                .padding(.top, 6)
        } else if line.hasPrefix("# ") {
            Text(line.dropFirst(2))
                .font(.system(size: 17.0 * z, weight: .bold))
                .foregroundStyle(p.textPrimary)
                .padding(.top, 6)
        } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
            HStack(alignment: .top, spacing: 6) {
                Text("•").foregroundStyle(p.accent)
                Text(inlineMarkdown(String(line.dropFirst(2))))
                    .font(.system(size: 12.5 * z))
                    .foregroundStyle(p.textPrimary)
            }
        } else if line.hasPrefix("```") {
            Text(line)
                .font(.system(size: 11.0 * z, design: .monospaced))
                .foregroundStyle(p.textMuted)
        } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
            Spacer().frame(height: 4)
        } else {
            Text(inlineMarkdown(line))
                .font(.system(size: 12.5 * z))
                .foregroundStyle(p.textPrimary)
        }
    }

    func inlineMarkdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}
