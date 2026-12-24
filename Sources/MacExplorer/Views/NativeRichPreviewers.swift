import SwiftUI
import AppKit
import WebKit
@preconcurrency import PDFKit
import AVKit
import AVFoundation
import QuickLookUI

private struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
}

/// Renders local HTML / HTM / SVG as a live site inside the Preview Pane
/// (allowing relative CSS, JS, and images in the same folder while blocking popup windows).
public struct HTMLWebPreviewView: NSViewRepresentable {
    public let url: URL
    public let zoomFactor: CGFloat

    public init(url: URL, zoomFactor: CGFloat = 1.0) {
        self.url = url
        self.zoomFactor = zoomFactor
    }

    @MainActor
    public final class Coordinator: NSObject, WKNavigationDelegate {
        var loadedURL: URL?

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            // Only allow local file:// navigations inside the previewed directory; block outbound/external URLs
            if let target = navigationAction.request.url, target.isFileURL {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        // Disable JavaScript in local HTML/SVG preview to prevent arbitrary script execution & exfiltration
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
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

    public static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.navigationDelegate = nil
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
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

    @MainActor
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
        Task { @MainActor in
            let boxed = await Task.detached(priority: .userInitiated) {
                UncheckedSendableBox(value: PDFDocument(url: std))
            }.value
            if coordinator.loadedURL == std {
                view.document = boxed.value
                if shouldAutoFit {
                    view.autoScales = true
                    view.scaleFactor = view.scaleFactorForSizeToFit
                }
            }
        }
    }
}

/// Inline Video & Audio player via Apple AVKit (stops cleanly on dismantle).
public struct NativeMediaPreviewView: NSViewRepresentable {
    public let url: URL

    @MainActor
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
        let asset = AVURLAsset(url: std, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        view.player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
    }
}

/// Embedded native macOS QLPreviewView for Word, Excel, PowerPoint, Pages, Numbers, Keynote, RTF
/// with optical Zoom Out (< 100%), Zoom In (> 100%) + smooth horizontal trackpad panning & scrollbar.
public struct EmbeddedQuickLookView: NSViewRepresentable {
    public let url: URL
    public let zoomFactor: CGFloat

    public init(url: URL, zoomFactor: CGFloat = 1.0) {
        self.url = url
        self.zoomFactor = zoomFactor
    }

    @MainActor
    public final class Coordinator {
        var loadedURL: URL?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> ZoomableQLContainerView {
        let container = ZoomableQLContainerView()
        loadIfNeeded(container, coordinator: context.coordinator)
        container.setZoom(zoomFactor)
        return container
    }

    public func updateNSView(_ container: ZoomableQLContainerView, context: Context) {
        loadIfNeeded(container, coordinator: context.coordinator)
        container.setZoom(zoomFactor)
    }

    public static func dismantleNSView(_ container: ZoomableQLContainerView, coordinator: Coordinator) {
        container.teardown()
    }

    private func loadIfNeeded(_ container: ZoomableQLContainerView, coordinator: Coordinator) {
        let std = url.standardizedFileURL
        guard coordinator.loadedURL != std else { return }
        coordinator.loadedURL = std
        container.previewView.previewItem = std as NSURL
        container.resetScrollPosition()
    }
}

/// AppKit container that hosts `QLPreviewView` inside an `NSScrollView` and forwards horizontal
/// trackpad scroll gestures so zoomed-in Office documents (`> 100%`) pan smoothly left & right.
public final class ZoomableQLContainerView: NSView {
    public let previewView: QLPreviewView
    private let scrollView = NSScrollView()
    private let documentHost = NSView()
    private var zoomFactor: CGFloat = 1.0
    nonisolated(unsafe) private var scrollMonitor: Any?

    public override init(frame frameRect: NSRect) {
        self.previewView = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        super.init(frame: frameRect)
        self.previewView.autostarts = true
        self.previewView.wantsLayer = true

        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = documentHost

        documentHost.wantsLayer = true
        documentHost.addSubview(previewView)
        addSubview(scrollView)

        installHorizontalPanMonitor()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    public func teardown() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
        previewView.close()
    }

    public func setZoom(_ zoom: CGFloat) {
        let clamped = max(0.5, min(4.0, zoom))
        guard abs(clamped - zoomFactor) > 0.005 else { return }
        zoomFactor = clamped
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    public func resetScrollPosition() {
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    public override func layout() {
        super.layout()
        scrollView.frame = bounds
        let w = max(1, bounds.width)
        let h = max(1, bounds.height)
        let z = zoomFactor

        if abs(z - 1.0) < 0.01 {
            scrollView.hasHorizontalScroller = false
            documentHost.frame = NSRect(x: 0, y: 0, width: w, height: h)
            previewView.frame = NSRect(x: 0, y: 0, width: w, height: h)
            previewView.layer?.sublayerTransform = CATransform3DIdentity
            previewView.layer?.transform = CATransform3DIdentity
        } else if z < 1.0 {
            // Zoom OUT: give QLPreviewView a wider virtual viewport (w/z, h/z) and scale down to fit 100%
            scrollView.hasHorizontalScroller = false
            documentHost.frame = NSRect(x: 0, y: 0, width: w, height: h)
            previewView.frame = NSRect(x: 0, y: 0, width: w / z, height: h / z)
            previewView.layer?.anchorPoint = CGPoint(x: 0, y: 0)
            previewView.layer?.position = CGPoint(x: 0, y: 0)
            previewView.layer?.transform = CATransform3DMakeScale(z, z, 1.0)
        } else {
            // Zoom IN (> 100%): expand documentHost horizontally by z and scale previewView on GPU
            // so horizontal trackpad swipe + scrollbar pan smoothly across the magnified page!
            scrollView.hasHorizontalScroller = true
            scrollView.autohidesScrollers = false
            let scaledW = w * z
            let scaledH = max(h, h * z)
            documentHost.frame = NSRect(x: 0, y: 0, width: scaledW, height: scaledH)
            previewView.frame = NSRect(x: 0, y: 0, width: w, height: scaledH / z)
            previewView.layer?.anchorPoint = CGPoint(x: 0, y: 0)
            previewView.layer?.position = CGPoint(x: 0, y: 0)
            previewView.layer?.transform = CATransform3DMakeScale(z, z, 1.0)
        }
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func installHorizontalPanMonitor() {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.zoomFactor > 1.01 else { return event }
            guard event.window === self.window else { return event }
            let localPt = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(localPt) else { return event }

            let dx = event.scrollingDeltaX
            guard abs(dx) > 0.1 else { return event }

            let clipView = self.scrollView.contentView
            let maxX = max(0, self.documentHost.bounds.width - clipView.bounds.width)
            guard maxX > 0 else { return event }

            let step = event.hasPreciseScrollingDeltas ? dx : dx * 18
            let nextX = min(max(0, clipView.bounds.origin.x - step), maxX)
            clipView.scroll(to: NSPoint(x: nextX, y: clipView.bounds.origin.y))
            self.scrollView.reflectScrolledClipView(clipView)
            return event
        }
    }
}

/// Live animated GIF player via AppKit NSImageView (`animates = true`).
public struct AnimatedImagePreviewView: NSViewRepresentable {
    public let url: URL

    @MainActor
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
        Task { @MainActor in
            let boxed = await Task.detached(priority: .userInitiated) {
                UncheckedSendableBox(value: NSImage(contentsOf: std))
            }.value
            if coordinator.loadedURL == std {
                view.image = boxed.value
            }
        }
    }
}

/// HTML5 WebKit media player for `.webm` / `.ogv` (video) and `.ogg` / `.opus` (audio) with clean teardown on dismantle.
public struct WebMediaPreviewView: NSViewRepresentable {
    public let url: URL
    public let isVideo: Bool

    @MainActor
    public final class Coordinator {
        var loadedURL: URL?
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.defaultWebpagePreferences.allowsContentJavaScript = false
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
