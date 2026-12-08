import AppKit
import Testing
@testable import AppBundle
@testable import OpenTile

struct ScrollingTileTests {
    private struct WindowAttributes: AxUiElementMock {
        let values: [String: Any]

        func get<Attr: ReadableAttr>(_ attr: Attr) -> Attr.T? {
            values[attr.key].flatMap { attr.getter($0 as AnyObject) }
        }

        func containingWindowId() -> CGWindowID? { nil }
    }

    @Test func heliumMainWindowTilesWhileDialogsStayFloating() {
        let mainWindow = WindowAttributes(values: [Ax.subroleAttr.key: "AXStandardWindow", Ax.modalAttr.key: false])
        let modalWindow = WindowAttributes(values: [Ax.subroleAttr.key: "AXStandardWindow", Ax.modalAttr.key: true])
        let dialog = WindowAttributes(values: [Ax.subroleAttr.key: "AXDialog", Ax.modalAttr.key: false])
        #expect(!mainWindow.isDialogHeuristic(.helium, .normalWindow))
        #expect(mainWindow.isDialogHeuristic(.helium, nil))
        #expect(modalWindow.isDialogHeuristic(.helium, .normalWindow))
        #expect(dialog.isDialogHeuristic(.helium, .normalWindow))
    }

    @Test @MainActor func workspaceCanOverrideDefaultScrolling() {
        let original = Workspace.openTileScrollingByDefault
        let workspace = Workspace.get(byName: "scrolling-default-test")
        defer {
            Workspace.openTileScrollingByDefault = original
            workspace.openTileScrollingOverride = nil
        }
        Workspace.openTileScrollingByDefault = true
        #expect(workspace.openTileScrolling)
        workspace.useExplicitRootLayout()
        #expect(!workspace.openTileScrolling)
        workspace.openTileScrollingOverride = nil
        #expect(workspace.openTileScrolling)
    }

    @Test func singleColumnFillsTheViewport() {
        let layout = ScrollingTileLayout(width: 1000, weights: [300], gap: 8)
        #expect(layout.columns == [0..<1000])
        #expect(layout.stops == [0])
        #expect(layout.maximumOffset == 0)
    }

    @Test func addingAColumnKeepsTheExistingWidthsAndGaps() {
        let two = ScrollingTileLayout(width: 1000, weights: [400, 400], gap: 8)
        let three = ScrollingTileLayout(width: 1000, weights: [400, 400, 400], gap: 8)
        #expect(three.columns.starts(with: two.columns))
        #expect(three.columns == [0..<760, 768..<1528, 1536..<2296])
        #expect(three.stops == [0, 648, 1296])
        #expect(three.clamp(-100) == 0)
        #expect(three.clamp(3000) == 1296)
    }

    @Test func eachSnapFullyShowsItsColumnEvenWithMixedWidths() {
        let width: CGFloat = 850
        let layout = ScrollingTileLayout(width: width, weights: [10, 2400, 400, 1300], gap: 12)
        for (column, stop) in zip(layout.columns, layout.stops) {
            #expect(column.lowerBound >= stop)
            #expect(column.upperBound <= stop + width)
        }
    }

    @Test func releaseVelocitySelectsTheNextColumnAndStaysWithinTheStrip() {
        let layout = ScrollingTileLayout(width: 1000, weights: [400, 400, 400], gap: 8)
        #expect(layout.destination(offset: 200, velocity: 0) == 0)
        #expect(layout.destination(offset: 200, velocity: 1800) == 1)
        #expect(layout.destination(offset: 700, velocity: -4000) == 0)
        #expect(layout.destination(offset: 1200, velocity: 4000) == 2)
    }

    @Test func snapArrivesExactlyWithoutOvershootAtCommonRefreshRates() {
        for (from, to, velocity) in [(0.0, 648.0, 4000.0), (648, 0, -4000), (600, 648, -4000)] {
            let motion = ScrollingTileMotion(from: from, to: to, velocity: velocity, start: 1)
            for rate in [60.0, 120.0] {
                var previous = from
                for frame in 1...Int(ScrollingTileMotion.duration * rate) {
                    let next = motion.offset(at: 1 + Double(frame) / rate)
                    #expect(abs(to - next) < abs(to - previous))
                    #expect((min(from, to)...max(from, to)).contains(next))
                    previous = next
                }
            }
            #expect(motion.offset(at: 1.5) == CGFloat(to))
        }
    }

    @Test func snapCarriesReleaseVelocityAndArrivesAtRest() {
        let motion = ScrollingTileMotion(from: 0, to: 648, velocity: 4000, start: 1)
        let interval = 0.0001
        let initialSpeed = motion.offset(at: 1 + interval) / interval
        #expect(abs(initialSpeed - 4000) < 10)

        let end = 1 + ScrollingTileMotion.duration
        let finalSpeed = (motion.offset(at: end) - motion.offset(at: end - interval)) / interval
        #expect(abs(finalSpeed) < 10)
    }

    @Test @MainActor func onlyTheExplicitChordCanClaimScrollInput() {
        #expect(TileScrollInput.matches([.command, .control]))
        #expect(TileScrollInput.matches([.command, .control, .capsLock]))
        #expect(!TileScrollInput.matches([.command]))
        #expect(!TileScrollInput.matches([.command, .control, .option]))
    }
}
