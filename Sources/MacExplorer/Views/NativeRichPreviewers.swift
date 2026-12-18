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
    public let zoomFactor: CGFloat

    public init(url: URL, zoomFactor: CGFloat = 1.0) {
        self.url = url
        self.zoomFactor = zoomFactor
    }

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
        webView.pageZoom = zoomFactor
        loadIfNeeded(webView, coordinator: context.coordinator)
        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        if abs(webView.pageZoom - zoomFactor) > 0.01 {
            webView.pageZoom = zoomFactor
        }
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

/// Full multi-page interactive PDF reader via Apple PDFKit with live Auto-Fit and manual Zoom In/Out support.
public struct NativePDFPreviewView: NSViewRepresentable {
    public let url: URL
    public let zoomFactor: CGFloat
    public let autoFit: Bool
    public let fitToken: Int

    public init(url: URL, zoomFactor: CGFloat = 1.0, autoFit: Bool = true, fitToken: Int = 0) {
        self.url = url
        self.zoomFactor = zoomFactor
        self.autoFit = autoFit
        self.fitToken = fitToken
    }

    public final class Coordinator {
        var loadedURL: URL?
        var lastZoom: CGFloat = 1.0
        var lastAutoFit: Bool = true
        var lastFitToken: Int = 0
        var baseFitScale: CGFloat = 1.0
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = autoFit
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .textBackgroundColor
        loadIfNeeded(view, coordinator: context.coordinator)
        return view
    }

    public func updateNSView(_ view: PDFView, context: Context) {
        loadIfNeeded(view, coordinator: context.coordinator)
        let coord = context.coordinator
        if autoFit {
            if !view.autoScales || coord.lastFitToken != fitToken || !coord.lastAutoFit {
                view.autoScales = true
                if view.document != nil {
                    view.scaleFactor = view.scaleFactorForSizeToFit
                }
            }
            coord.lastAutoFit = true
            coord.lastFitToken = fitToken
            coord.lastZoom = 1.0
        } else if coord.lastAutoFit || abs(coord.lastZoom - zoomFactor) > 0.01 {
            if coord.lastAutoFit {
                coord.baseFitScale = max(0.25, view.scaleFactorForSizeToFit)
            }
            coord.lastAutoFit = false
            coord.lastZoom = zoomFactor
            view.autoScales = false
            view.scaleFactor = coord.baseFitScale * zoomFactor
        }
    }

    private func loadIfNeeded(_ view: PDFView, coordinator: Coordinator) {
        let std = url.standardizedFileURL
        guard coordinator.loadedURL != std else { return }
        coordinator.loadedURL = std
        let shouldAutoFit = autoFit
        // Load PDFDocument off the main thread to avoid UI hitch on huge PDFs
        Task.detached(priority: .userInitiated) {
            let doc = PDFDocument(url: std)
            await MainActor.run {
                if coordinator.loadedURL == std {
                    view.document = doc
                    if shouldAutoFit {
                        view.autoScales = true
                        view.scaleFactor = view.scaleFactorForSizeToFit
                    }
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

/// Live animated GIF player via AppKit NSImageView (`animates = true`).
public struct AnimatedImagePreviewView: NSViewRepresentable {
    public let url: URL

    public final class Coordinator {
        var loadedURL: URL?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.animates = true
        view.imageScaling = .scaleProportionallyDown
        view.imageAlignment = .alignCenter
        loadIfNeeded(view, coordinator: context.coordinator)
        return view
    }

    public func updateNSView(_ view: NSImageView, context: Context) {
        loadIfNeeded(view, coordinator: context.coordinator)
    }

    private func loadIfNeeded(_ view: NSImageView, coordinator: Coordinator) {
        let std = url.standardizedFileURL
        guard coordinator.loadedURL != std else { return }
        coordinator.loadedURL = std
        Task.detached(priority: .userInitiated) {
            let img = NSImage(contentsOf: std)
            await MainActor.run {
                if coordinator.loadedURL == std {
                    view.image = img
                }
            }
        }
    }
}

/// HTML5 WebKit media player for `.webm` / `.ogv` (video) and `.ogg` / `.opus` (audio) with clean teardown on dismantle.
public struct WebMediaPreviewView: NSViewRepresentable {
    public let url: URL
    public let isVideo: Bool

    public final class Coordinator {
        var loadedURL: URL?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: config)
        loadIfNeeded(webView, coordinator: context.coordinator)
        return webView
    }

    public func updateNSView(_ webView: WKWebView, context: Context) {
        loadIfNeeded(webView, coordinator: context.coordinator)
    }

    public static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.loadHTMLString("", baseURL: nil)
    }

    private func loadIfNeeded(_ webView: WKWebView, coordinator: Coordinator) {
        let std = url.standardizedFileURL
        guard coordinator.loadedURL != std else { return }
        coordinator.loadedURL = std
        let filename = std.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? std.lastPathComponent
        let tag = isVideo
            ? "<video controls playsinline style=\"max-width:100%;max-height:100%;\" src=\"\(filename)\"></video>"
            : "<audio controls style=\"width:90%;max-width:420px;\" src=\"\(filename)\"></audio>"
        let bg = isVideo ? "#111" : "transparent"
        let html = """
        <!doctype html><html><body style="margin:0;background:\(bg);display:flex;align-items:center;justify-content:center;height:100vh;overflow:hidden;">
        \(tag)
        </body></html>
        """
        webView.loadHTMLString(html, baseURL: std.deletingLastPathComponent())
    }
}
