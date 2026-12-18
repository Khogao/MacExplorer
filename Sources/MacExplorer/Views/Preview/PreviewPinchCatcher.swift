import SwiftUI
import AppKit

/// Turns trackpad pinch gestures over the preview body into preview zoom (images, video frames)
/// or text size (text, Office, PDF, e-book). Child AppKit views (PDFView, WKWebView, Quick Look)
/// would otherwise swallow or ignore the gesture, so a local event monitor handles it first.
struct PreviewPinchCatcher: NSViewRepresentable {
    let isActive: @MainActor () -> Bool
    let onPinch: @MainActor (CGFloat) -> Void

    func makeNSView(context: Context) -> PinchCatcherView {
        let view = PinchCatcherView()
        view.isActive = isActive
        view.onPinch = onPinch
        return view
    }

    func updateNSView(_ view: PinchCatcherView, context: Context) {
        view.isActive = isActive
        view.onPinch = onPinch
    }

    static func dismantleNSView(_ view: PinchCatcherView, coordinator: ()) {
        view.removeMonitor()
    }
}

final class PinchCatcherView: NSView {
    var isActive: @MainActor () -> Bool = { true }
    var onPinch: @MainActor (CGFloat) -> Void = { _ in }
    nonisolated(unsafe) private var monitor: Any?

    // Never take clicks or scrolls: this view only watches for pinch events.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeMonitor()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            // Local monitors run on the main thread; pass plain values, not the NSEvent, into the actor.
            let windowNumber = event.windowNumber
            let point = event.locationInWindow
            let magnification = event.magnification
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, let window = self.window, window.windowNumber == windowNumber, self.isActive() else { return false }
                guard self.bounds.contains(self.convert(point, from: nil)) else { return false }
                self.onPinch(magnification)
                return true
            }
            return handled ? nil : event
        }
    }

    func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}
