import AppKit
import Common

struct ScrollingTileLayout: Equatable {
    let columns: [Range<CGFloat>]
    let stops: [CGFloat]
    let maximumOffset: CGFloat

    init(width: CGFloat, weights: [CGFloat], gap: CGFloat) {
        let average = weights.reduce(0, +) / CGFloat(max(1, weights.count))
        var next: CGFloat = 0
        columns = weights.map { weight in
            let columnWidth = weights.count == 1 ? width : min(width, max(width * 0.4, width * 0.76 + weight - average))
            let column = next..<(next + columnWidth)
            next = column.upperBound + max(0, gap)
            return column
        }
        let limit = max(0, (columns.last?.upperBound ?? 0) - width)
        maximumOffset = limit
        stops = columns.map { min(limit, max(0, ($0.lowerBound + $0.upperBound - width) / 2)) }
    }

    func clamp(_ offset: CGFloat) -> CGFloat { min(maximumOffset, max(0, offset)) }

    func destination(offset: CGFloat, velocity: CGFloat) -> Int? {
        let projected = clamp(offset + velocity * 0.16)
        return stops.indices.min { abs(stops[$0] - projected) < abs(stops[$1] - projected) }
    }
}

struct ScrollingTileMotion {
    let from: CGFloat
    let to: CGFloat
    let velocity: CGFloat
    let start: TimeInterval
    static let duration = 0.32

    private var tangent: CGFloat {
        guard from != to else { return 0 }
        // A normalized starting slope between 0 and 3 keeps the cubic monotonic.
        return min(3, max(0, velocity * Self.duration / (to - from)))
    }

    func offset(at now: TimeInterval) -> CGFloat {
        let t = min(1, max(0, (now - start) / Self.duration))
        let progress = t * t * (3 - 2 * t) + tangent * t * (1 - t) * (1 - t)
        return from + (to - from) * progress
    }

    func speed(at now: TimeInterval) -> CGFloat {
        let t = min(1, max(0, (now - start) / Self.duration))
        let slope = (1 - t) * (6 * t + tangent * (1 - 3 * t))
        return (to - from) * slope / Self.duration
    }
}

@MainActor
final class ScrollingTileFrames {
    struct Entry {
        let node: TreeNode
        let physical: Rect
        let virtual: Rect
    }

    var frames: [Entry] = []
}

extension Workspace {
    @MainActor func reconcileOpenTileScrollingRoot() {
        if openTileScrolling && monitors.count == 1 && TrayMenuModel.shared.isEnabled {
            guard openTileScrollingPreviousLayout == nil else { return }
            let root = rootTilingContainer
            openTileScrollingPreviousLayout = (root.orientation, root.layout)
            root.changeOrientation(.h)
            root.layout = .tiles
        } else if let previous = openTileScrollingPreviousLayout {
            let root = rootTilingContainer
            root.changeOrientation(previous.orientation)
            root.layout = previous.layout
            openTileScrollingPreviousLayout = nil
        }
    }

    @MainActor func useExplicitRootLayout() {
        guard openTileScrolling else { return }
        openTileScrollingOverride = false
        openTileScrollingPreviousLayout = nil
    }

    @MainActor var usesOpenTileScrolling: Bool {
        guard openTileScrolling, TrayMenuModel.shared.isEnabled, isVisible, monitors.count == 1 else { return false }
        let root = rootTilingContainer
        return root.orientation == .h && root.layout == .tiles && root.mostRecentWindowRecursive?.isFullscreen != true
    }
}

@MainActor
final class ScrollingTiles: NSObject {
    static let shared = ScrollingTiles()

    private struct Scene {
        let workspace: Workspace
        let viewport: Rect
        let parking: CGPoint
        let layout: ScrollingTileLayout
        let columns: [TreeNode]
        let frames: [ScrollingTileFrames.Entry]
        let selected: Int
    }

    private var scene: Scene?
    private var offset: CGFloat = 0
    private var displayedOffset: CGFloat = 0
    private var writtenFrames: [UInt32: CGRect] = [:]
    private var parked: Set<UInt32> = []
    private var lastInput: (time: TimeInterval, phased: Bool)?
    private var velocity: CGFloat = 0
    private var motion: ScrollingTileMotion?
    private var resizeMotions: [ObjectIdentifier: TileResizeMotion] = [:]
    private var focusOnArrival: Int?
    private var invalidateDisplayLink: (() -> Void)?

    func install(workspace: Workspace, viewport: Rect, layout: ScrollingTileLayout,
                 columns: [TreeNode], frames: [ScrollingTileFrames.Entry]) {
        guard !columns.isEmpty else { clear(workspace); return }
        let root = workspace.rootTilingContainer
        let focusedColumn = focus.windowOrNil?.parentsWithSelf.first { $0.parent === root }
        let selected = (focusedColumn ?? root.mostRecentChild)?.ownIndex ?? 0
        let previous = scene
        let sameViewport = previous?.workspace === workspace
            && previous?.viewport.topLeftCorner == viewport.topLeftCorner && previous?.viewport.size == viewport.size
        let sameColumns = sameViewport && previous?.columns == columns && previous?.layout == layout
        // Use the engine's corner-hiding convention for tiles that leave the display entirely.
        let corner = workspace.workspaceMonitor.rect.bottomRightCorner - CGPoint(x: 1, y: 1)
        if !sameViewport { reset() }
        let currentIDs = Set(frames.compactMap { ($0.node as? Window)?.windowId })
        writtenFrames = writtenFrames.filter { currentIDs.contains($0.key) }
        parked.formIntersection(currentIDs)
        let next = Scene(workspace: workspace, viewport: viewport, parking: corner, layout: layout,
                         columns: columns, frames: frames, selected: selected)
        scene = next

        if sameViewport, let previous, beginResize(from: previous, to: next) { return }

        if sameColumns && previous?.selected == selected && (lastInput != nil || motion != nil || !resizeMotions.isEmpty) {
            render(at: displayedOffset)
        } else {
            lastInput = nil
            focusOnArrival = nil
            settle(at: selected, animated: sameViewport)
        }
    }

    private func beginResize(from previous: Scene, to next: Scene) -> Bool {
        guard !isLeftMouseButtonDown, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            resizeMotions.removeAll()
            return false
        }
        let sameFrames = previous.frames.count == next.frames.count && zip(previous.frames, next.frames).allSatisfy {
            $0.node === $1.node && $0.physical.cgFrame == $1.physical.cgFrame
        }
        guard !sameFrames else { return false }
        let oldFrames = Dictionary(uniqueKeysWithValues: previous.frames.map { (ObjectIdentifier($0.node), $0.physical.cgFrame) })
        guard !resizeMotions.isEmpty || next.frames.contains(where: { entry in
            guard let old = oldFrames[ObjectIdentifier(entry.node)] else { return false }
            return entry.physical.size != old.size
        }), startClock() else { return false }

        let now = ProcessInfo.processInfo.systemUptime
        let target = next.layout.stops[next.selected]
        // Rebase old strip frames so the viewport can settle with the same easing as the resize.
        let shift = target.rounded() - displayedOffset.rounded()
        var updated: [ObjectIdentifier: TileResizeMotion] = [:]
        for entry in next.frames {
            let key = ObjectIdentifier(entry.node)
            guard let old = oldFrames[key] else { continue }
            let current = resizeMotions[key]?.frame(at: now) ?? old
            let from = current.offsetBy(dx: shift, dy: 0)
            let to = entry.physical.cgFrame
            if from != to { updated[key] = TileResizeMotion(from: from, to: to, start: now) }
        }
        resizeMotions = updated
        lastInput = nil
        motion = nil
        focusOnArrival = nil
        offset = target
        render(at: target, time: now)
        if resizeMotions.isEmpty { stopClock() }
        return true
    }

    func clear(_ workspace: Workspace) {
        if let scene, scene.workspace === workspace || !scene.workspace.isVisible { reset() }
    }

    func reset() {
        stopClock()
        scene = nil
        writtenFrames.removeAll()
        parked.removeAll()
        lastInput = nil
        velocity = 0
        motion = nil
        resizeMotions.removeAll()
        focusOnArrival = nil
    }

    func isParked(_ id: UInt32) -> Bool { parked.contains(id) }

    func geometryChanged(_ id: UInt32?, mouseDown: Bool) -> Bool {
        guard let id, writtenFrames[id] != nil else { return false }
        if mouseDown {
            writtenFrames[id] = nil
            return false
        }
        return invalidateDisplayLink != nil
    }

    func scroll(by delta: CGFloat, phased: Bool) -> Bool {
        guard delta.isFinite, delta != 0, let scene,
              scene.workspace === focus.workspace, scene.workspace.usesOpenTileScrolling,
              scene.layout.stops.count > 1, scene.layout.maximumOffset > 0,
              !isLeftMouseButtonDown else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if let previous = lastInput, now - previous.time < 0.09 {
            let instantaneous = delta / max(1.0 / 120, now - previous.time)
            velocity = min(4_000, max(-4_000, velocity * 0.55 + instantaneous * 0.45))
        } else {
            offset = displayedOffset
            velocity = 0
        }
        lastInput = (now, phased)
        focusOnArrival = nil
        motion = nil
        offset = scene.layout.clamp(offset + delta)
        if !startClock() { finishInput(cancelled: true) }
        return true
    }

    func finishInput(cancelled: Bool) {
        guard let scene, let lastInput else { return }
        self.lastInput = nil
        let recentlyMoved = ProcessInfo.processInfo.systemUptime - lastInput.time < 0.09
        let releaseVelocity = recentlyMoved && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? velocity : 0
        let target = cancelled ? scene.selected : scene.layout.destination(offset: offset, velocity: releaseVelocity) ?? scene.selected
        focusOnArrival = target == scene.selected ? nil : target
        settle(at: target, animated: !cancelled, velocity: releaseVelocity)
    }

    func cancelInput() {
        guard let scene, lastInput != nil || motion != nil else { return }
        lastInput = nil
        focusOnArrival = nil
        settle(at: scene.selected, animated: false)
    }

    private func settle(at index: Int, animated: Bool, velocity: CGFloat? = nil) {
        guard let scene else { return }
        let target = scene.layout.stops[index]
        let from = scene.layout.clamp(displayedOffset)
        offset = target
        if animated, target != from, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, startClock() {
            let now = ProcessInfo.processInfo.systemUptime
            motion = ScrollingTileMotion(from: from, to: target, velocity: velocity ?? motion?.speed(at: now) ?? 0,
                                         start: now)
            render(at: from)
        } else {
            motion = nil
            if resizeMotions.isEmpty { stopClock() }
            render(at: target)
            finishFocus()
        }
    }

    private func startClock() -> Bool {
        if invalidateDisplayLink != nil { return true }
        guard #available(macOS 14.0, *), let screen = NSScreen.screens.first else { return false }
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        let peakRate = Float(max(1, screen.maximumFramesPerSecond))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, peakRate), maximum: peakRate, preferred: peakRate)
        link.add(to: .main, forMode: .common)
        invalidateDisplayLink = { link.invalidate() }
        return true
    }

    private func stopClock() {
        invalidateDisplayLink?()
        invalidateDisplayLink = nil
    }

    @objc private func tick(_ sender: NSObject) {
        guard let scene, scene.workspace.usesOpenTileScrolling else { reset(); return }
        if isLeftMouseButtonDown || focus.workspace !== scene.workspace {
            lastInput = nil
            focusOnArrival = nil
            motion = nil
            resizeMotions.removeAll()
            stopClock()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let resize = resizeMotions.values.first, now - resize.start >= TileResizeMotion.duration || reduceMotion {
            resizeMotions.removeAll()
        }
        if let motion {
            if now - motion.start >= ScrollingTileMotion.duration || reduceMotion {
                self.motion = nil
                render(at: motion.to, time: now)
                finishFocus()
            } else {
                render(at: motion.offset(at: now), time: now)
            }
        } else {
            render(at: offset, time: now)
            if let lastInput, now - lastInput.time > (lastInput.phased ? 0.48 : 0.10) {
                finishInput(cancelled: false)
            }
        }
        if lastInput == nil && motion == nil && resizeMotions.isEmpty { stopClock() }
    }

    private func finishFocus() {
        guard let scene, let index = focusOnArrival else { return }
        focusOnArrival = nil
        let column = scene.columns[index]
        guard column.parent === scene.workspace.rootTilingContainer,
              let window = (column as? Window) ?? column.mostRecentWindowRecursive,
              window.nodeWorkspace === scene.workspace, window.focusWindow() else { return }
        window.nativeFocus()
        scheduleCancellableCompleteRefreshSession(.menuBarButton)
    }

    private func render(at offset: CGFloat, time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard let scene else { return }
        displayedOffset = offset
        let shift = offset.rounded()
        for entry in scene.frames {
            if let window = entry.node as? Window, window.windowId == currentlyManipulatedWithMouseWindowId { continue }
            let frame = resizeMotions[ObjectIdentifier(entry.node)]?.frame(at: time) ?? entry.physical.cgFrame
            let physical = Rect(topLeftX: frame.minX - shift, topLeftY: frame.minY, width: frame.width, height: frame.height)
            let visible = physical.maxX > scene.viewport.minX && physical.minX < scene.viewport.maxX
            entry.node.lastAppliedLayoutPhysicalRect = visible ? physical : nil
            entry.node.lastAppliedLayoutVirtualRect = visible ? entry.virtual.copy(\.topLeftX, entry.virtual.minX - shift) : nil
            guard let window = entry.node as? MacWindow, window.nodeWorkspace === scene.workspace,
                  window.parent is TilingContainer, !window.isHiddenInCorner else { continue }
            let id = window.windowId
            let origin = visible ? physical.topLeftCorner : scene.parking
            if visible { parked.remove(id) } else { parked.insert(id) }
            let target = CGRect(origin: origin, size: visible ? physical.size : entry.physical.size)
            guard writtenFrames[id] != target else { continue }
            writtenFrames[id] = target
            TileResizeAnimator.shared.cancel(id)
            window.macApp.setAxFrame(id, origin, target.size, scrolling: true)
        }
    }
}
