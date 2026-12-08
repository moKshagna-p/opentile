import AppKit
import Common

/// A short ease-out, sampled on one clock for all neighboring tiles.
struct TileResizeMotion {
    let from: CGRect
    let to: CGRect
    let start: TimeInterval
    static let duration: TimeInterval = 0.16

    func frame(at time: TimeInterval) -> CGRect {
        let t = min(1, max(0, (time - start) / Self.duration))
        let progress = 1 - pow(1 - t, 3)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        return CGRect(x: mix(from.minX, to.minX), y: mix(from.minY, to.minY),
                      width: mix(from.width, to.width), height: mix(from.height, to.height))
    }
}

@MainActor
final class TileResizeAnimator {
    static let shared = TileResizeAnimator()
    private var motions: [UInt32: TileResizeMotion] = [:]
    private var ticker: Task<Void, Never>?
    private var deferredRefresh: RefreshSessionEvent?
    private let refresh: (RefreshSessionEvent) -> Void

    init(refresh: @escaping (RefreshSessionEvent) -> Void = { scheduleCancellableCompleteRefreshSession($0) }) {
        self.refresh = refresh
    }

    var isAnimating: Bool { ticker != nil }

    // Frame writes emit geometry notifications; reconcile once the animation settles.
    func deferRefresh(_ event: RefreshSessionEvent, for id: UInt32?, mouseDown: Bool = isLeftMouseButtonDown) -> Bool {
        guard !mouseDown, let id, motions[id] != nil else { return false }
        deferredRefresh = event
        return true
    }

    func schedule(_ id: UInt32, from: CGRect, to: CGRect, at time: TimeInterval) {
        motions[id] = TileResizeMotion(from: from, to: to, start: time)
        startTicker()
    }

    func animateResize(_ id: UInt32, from previous: CGRect?, to target: CGRect, at time: TimeInterval) -> Bool {
        if motions[id]?.to == target { return true }
        guard let previous, previous.size != target.size else { return false }
        let current = motions[id]?.frame(at: time) ?? previous
        guard current != target else { return false }
        schedule(id, from: current, to: target, at: time)
        return true
    }

    func cancel(_ id: UInt32) {
        motions.removeValue(forKey: id)
        if motions.isEmpty { ticker?.cancel(); ticker = nil }
        refreshIfIdle()
    }

    func cancelAll() {
        ticker?.cancel()
        ticker = nil
        motions.removeAll()
        deferredRefresh = nil // Shutdown must not queue more engine work.
    }

    private func refreshIfIdle() {
        guard motions.isEmpty, let event = deferredRefresh else { return }
        deferredRefresh = nil
        refresh(event)
    }

    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Task { @MainActor in
            while !Task.isCancelled {
                tick(at: ProcessInfo.processInfo.systemUptime)
                if motions.isEmpty { ticker = nil; return }
                do { try await Task.sleep(nanoseconds: 16_666_667) }
                catch { return }
            }
        }
    }

    func tick(at now: TimeInterval,
              skipAnimation: Bool = !TrayMenuModel.shared.isEnabled || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              applyFrame: (UInt32, CGRect) -> Bool = { id, frame in
        guard let window = MacWindow.allWindowsMap[id], !window.isHiddenInCorner else { return false }
        window.macApp.setAxFrame(id, frame.origin, frame.size)
        return true
    }) {
        for (id, motion) in motions {
            guard currentlyManipulatedWithMouseWindowId != id else {
                motions.removeValue(forKey: id)
                continue
            }
            let finished = now - motion.start >= TileResizeMotion.duration || skipAnimation
            let frame = finished ? motion.to : motion.frame(at: now)
            if !applyFrame(id, frame) || finished { motions.removeValue(forKey: id) }
        }
        refreshIfIdle()
    }
}
