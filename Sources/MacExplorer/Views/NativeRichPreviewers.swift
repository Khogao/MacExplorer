import SwiftUI
import AppKit
import WebKit
import PDFKit
import AVKit
import AVFoundation
import QuickLookUI

/// Renders local HTML / HTM / SVG as a live site inside the Preview Pane
/// (allowing relative CSS, JS, and images in the same folder while blocking popup windows).
public struct HTMLWebPreviewView: NSViewRepresentable {
    public let url: URL

    public final class Coordinator: NSObject {
        var loadedURL: URL?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: config)
        // Keep standard browser page background so unstyled HTML (black text) stays readable in Dark Mode
        webView.setValue(true, forKey: "drawsBackground")
        loadIfNeeded(webView, coordinator: context.coordinator)
        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        loadIfNeeded(webView, coordinator: context.coordinator)
    }

    private func loadIfNeeded(_ webView: WKWebView, coordinator: Coordinator) {
        let std = url.standardizedFileURL
        guard coordinator.loadedURL != std else { return }
        coordinator.loadedURL = std
        let readRoot = std.deletingLastPathComponent()
        webView.loadFileURL(std, allowingReadAccessTo: readRoot)
    }
}

/// Full multi-page interactive PDF reader via Apple PDFKit.
public struct NativePDFPreviewView: NSViewRepresentable {
    public let url: URL

    public final class Coordinator {
        var loadedURL: URL?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .textBackgroundColor
        loadIfNeeded(view, coordinator: context.coordinator)
        return view
    }

    public func updateNSView(_ view: PDFView, context: Context) {
        loadIfNeeded(view, coordinator: context.coordinator)
    }

    private func loadIfNeeded(_ view: PDFView, coordinator: Coordinator) {
        let std = url.standardizedFileURL
        guard coordinator.loadedURL != std else { return }
        coordinator.loadedURL = std
        // Load PDFDocument off the main thread to avoid UI hitch on huge PDFs
        Task.detached(priority: .userInitiated) {
            let doc = PDFDocument(url: std)
            await MainActor.run {
                if coordinator.loadedURL == std {
                    view.document = doc
                }
            }
        }
    }
}

/// Inline Video & Audio player via Apple AVKit (stops cleanly on dismantle).
public struct NativeMediaPreviewView: NSViewRepresentable {
    public let url: URL

    public final class Coordinator {
        var loadedURL: URL?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        loadIfNeeded(view, coordinator: context.coordinator)
        return view
    }

    public func updateNSView(_ view: AVPlayerView, context: Context) {
        loadIfNeeded(view, coordinator: context.coordinator)
    }

    public static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        view.player?.pause()
        view.player = nil
    }

    private func loadIfNeeded(_ view: AVPlayerView, coordinator: Coordinator) {
        let std = url.standardizedFileURL
        guard coordinator.loadedURL != std else { return }
        coordinator.loadedURL = std
        view.player?.pause()
        view.player = AVPlayer(url: std)
    }
}

/// Embedded native macOS QLPreviewView for Word, Excel, PowerPoint, Pages, Numbers, Keynote, RTF.
public struct EmbeddedQuickLookView: NSViewRepresentable {
    public let url: URL

    public final class Coordinator {
        var loadedURL: URL?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.autostarts = true
        loadIfNeeded(view, coordinator: context.coordinator)
        return view
    }

    public func updateNSView(_ view: QLPreviewView, context: Context) {
        loadIfNeeded(view, coordinator: context.coordinator)
    }

    public static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) {
        view.close()
    }

    private func loadIfNeeded(_ view: QLPreviewView, coordinator: Coordinator) {
        let std = url.standardizedFileURL
        guard coordinator.loadedURL != std else { return }
        coordinator.loadedURL = std
        view.previewItem = std as NSURL
    }
}
