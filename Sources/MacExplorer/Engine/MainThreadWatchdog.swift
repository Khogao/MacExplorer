import Foundation
import os

/// Lightweight `#if DEBUG` main-thread stall watchdog.
/// Pings `DispatchQueue.main` every 50 ms from a background utility queue and logs a warning
/// whenever the main thread fails to respond within 100 ms.
public final class MainThreadWatchdog: @unchecked Sendable {
    public static let shared = MainThreadWatchdog()

    private let thresholdMs: Double = 100.0
    private let pollIntervalNs: UInt64 = 50_000_000
    private let logger = Logger(subsystem: "com.phile.MacExplorer", category: "Watchdog")
    private let lock = OSAllocatedUnfairLock(initialState: State())

    private struct State {
        var timer: DispatchSourceTimer?
        var pingPending = false
        var pingStartUptimeNs: UInt64 = 0
        var lastLoggedStallNs: UInt64 = 0
    }

    private init() {}

    public func start() {
        #if DEBUG
        let shouldStart = lock.withLock { state -> Bool in
            if state.timer != nil { return false }
            let queue = DispatchQueue(label: "com.phile.MacExplorer.MainThreadWatchdog", qos: .utility)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .milliseconds(100), repeating: .nanoseconds(Int(pollIntervalNs)))
            timer.setEventHandler { [weak self] in
                self?.tick()
            }
            state.timer = timer
            timer.resume()
            return true
        }
        if shouldStart {
            logger.debug("[MainThreadWatchdog] Started (threshold: 100 ms)")
        }
        #endif
    }

    public func stop() {
        #if DEBUG
        lock.withLock { state in
            state.timer?.cancel()
            state.timer = nil
            state.pingPending = false
        }
        #endif
    }

    private func tick() {
        let now = DispatchTime.now().uptimeNanoseconds
        let action: (shouldPing: Bool, stalledMs: Double?) = lock.withLock { state in
            if state.pingPending {
                let elapsedMs = Double(now &- state.pingStartUptimeNs) / 1_000_000.0
                if elapsedMs >= thresholdMs, (now &- state.lastLoggedStallNs) >= 1_000_000_000 {
                    state.lastLoggedStallNs = now
                    return (false, elapsedMs)
                }
                return (false, nil)
            } else {
                state.pingPending = true
                state.pingStartUptimeNs = now
                return (true, nil)
            }
        }

        if let stalledMs = action.stalledMs {
            let formatted = String(format: "%.1f", stalledMs)
            logger.warning("[MainThreadWatchdog] Main thread stalled for \(formatted, privacy: .public) ms (> 100 ms)")
        }

        if action.shouldPing {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let ackNow = DispatchTime.now().uptimeNanoseconds
                let elapsedMs = self.lock.withLock { state -> Double? in
                    guard state.pingPending else { return nil }
                    let ms = Double(ackNow &- state.pingStartUptimeNs) / 1_000_000.0
                    state.pingPending = false
                    return ms
                }
                if let elapsedMs, elapsedMs >= self.thresholdMs {
                    let formatted = String(format: "%.1f", elapsedMs)
                    self.logger.warning("[MainThreadWatchdog] Main thread stall resolved after \(formatted, privacy: .public) ms")
                }
            }
        }
    }
}
