import AppKit
import AppBundle

@MainActor
final class TileScrollInput {
    var canScroll: () -> Bool = { true }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var tracking = false
    private var suppressMomentum = false

    static func matches(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.control, .command, .option, .shift]) == [.control, .command]
    }

    func start() -> Bool {
        if let tap { return CGEvent.tapIsEnabled(tap: tap) }
        let mask: CGEventMask = 1 << CGEventType.scrollWheel.rawValue
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            // The tap source runs on the main run loop.
            return MainActor.assumeIsolated {
                let input = Unmanaged<TileScrollInput>.fromOpaque(context).takeUnretainedValue()
                return input.consume(type, event) ? nil : Unmanaged.passUnretained(event)
            }
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    func stop() {
        cancel()
        suppressMomentum = false
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
    }

    func cancel() {
        tracking = false
        cancelOpenTileScrolling()
    }

    private func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancel()
            suppressMomentum = false
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type == .scrollWheel,
              tracking || suppressMomentum || event.flags.contains([.maskControl, .maskCommand]),
              let scroll = NSEvent(cgEvent: event) else { return false }
        if !scroll.momentumPhase.isEmpty {
            let consume = suppressMomentum
            if scroll.momentumPhase.contains(.ended) { suppressMomentum = false }
            return consume
        }
        let phase = scroll.phase
        if phase.contains(.began) || phase.contains(.mayBegin) || phase.isEmpty {
            if tracking { finishOpenTileScrolling(cancelled: false) }
            tracking = false
            suppressMomentum = false
        }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            if tracking { finishOpenTileScrolling(cancelled: phase.contains(.cancelled)) }
            tracking = false
            return suppressMomentum
        }
        let canContinue = canScroll()
        guard Self.matches(scroll.modifierFlags), canContinue else {
            if tracking { finishOpenTileScrolling(cancelled: !canContinue) }
            tracking = false
            return suppressMomentum
        }
        let dx = scroll.scrollingDeltaX
        guard tracking || abs(dx) > abs(scroll.scrollingDeltaY) else { return false }
        if scrollOpenTileLayout(by: -dx, phased: !phase.isEmpty) {
            tracking = !phase.isEmpty
            suppressMomentum = tracking
            return true
        }
        return tracking
    }
}
