import CoreGraphics
import IOKit.pwr_mgt
import Testing
@testable import BenihimeCore

struct DisplaySessionTests {
    private final class Driver: DisplayDriver {
        var available = true
        var connected = false
        var virtualID: CGDirectDisplayID? { connected ? 42 : nil }
        var mode = VirtualDisplaySpec(width: 1470, height: 956, pixelWidth: 2940, pixelHeight: 1912)
        var requested: [VirtualDisplaySpec] = []
        var result = true
        var connects: Int { requested.count }
        var panels: [CGDirectDisplayID] = []
        var current: DisplayRoute = .standalone
        func currentPanelMode() -> VirtualDisplaySpec? { mode }
        func connect(matching mode: VirtualDisplaySpec) -> Bool {
            requested.append(mode)
            connected = result
            return result
        }
        func route() -> DisplayRoute { current }
        func mirror(panel: CGDirectDisplayID) -> Bool { panels.append(panel); return result }
        func disconnect() { connected = false }
    }
    private let driver = Driver()
    private let assertion = DisplayAwakeAssertion(
        create: { $0.pointee = 23; return kIOReturnSuccess }, release: { _ in kIOReturnSuccess }
    )
    private var session: DisplaySession { DisplaySession(driver: driver, assertion: assertion) }

    @Test(arguments: [0.0, 30.0, 60.0])
    func prefersThirtyHertzAndOnlyFallsBackAtTheSameSize(accepted: Double) throws {
        var attempts: [Double] = []
        let mode = try #require(driver.mode)
        let result = mode.make { width, height, scale, rate -> Double? in
            #expect(width == 1470 && height == 956 && scale == 2)
            attempts.append(rate)
            return accepted == rate ? rate : nil
        }
        #expect(attempts == (accepted == 30 ? [30] : [30, 60]))
        #expect(result == (accepted == 0 ? nil : accepted))
    }

    @Test func logicalDimensionsMatchBothRetinaAndStandardDesktops() throws {
        let retina = try #require(VirtualDisplaySpec(width: 1710, height: 1107, pixelWidth: 3420, pixelHeight: 2214))
        #expect(retina.scale == 2)
        #expect(retina.matches(CGSize(width: 1710, height: 1107)))
        #expect(!retina.matches(CGSize(width: 3420, height: 2214)))
        #expect(!retina.matches(CGSize(width: 1280, height: 800)))
        let normal = try #require(VirtualDisplaySpec(width: 1440, height: 900, pixelWidth: 1440, pixelHeight: 900))
        #expect(normal.scale == 1 && normal.matches(CGSize(width: 1440, height: 900)))
        #expect(VirtualDisplaySpec(width: 0, height: 900, pixelWidth: 0, pixelHeight: 900) == nil)
        #expect(VirtualDisplaySpec(width: Int.max, height: 900, pixelWidth: 1440, pixelHeight: 900) == nil)
        #expect(VirtualDisplaySpec(width: 1440, height: 900, pixelWidth: 2880, pixelHeight: 900) == nil)
    }

    @Test func neverUsesAFixedSizeIfThePanelModeIsUnknown() {
        let display = session
        driver.mode = nil
        #expect(display.update(enabled: true, lidClosed: false, now: 0) == .unavailable)
        #expect(driver.connects == 0 && driver.panels.isEmpty)
        driver.mode = VirtualDisplaySpec(width: 1512, height: 982, pixelWidth: 3024, pixelHeight: 1964)
        #expect(display.update(enabled: true, lidClosed: false, now: 30) == .standalone)
        #expect(driver.requested.first == driver.mode)
    }

    @Test func mismatchedSizesPreventMirroringAndWaitForExplicitRetry() {
        let display = session
        driver.current = .sizeMismatch
        #expect(display.update(enabled: true, lidClosed: false, now: 0) == .preparing)
        #expect(driver.panels.isEmpty)
        #expect(display.update(enabled: true, lidClosed: false, now: 2) == .sizeMismatch)
        #expect(!driver.connected && !assertion.isActive && driver.panels.isEmpty)
        #expect(display.update(enabled: true, lidClosed: false, now: 60) == .sizeMismatch)
        #expect(driver.connects == 1)
        #expect(display.update(enabled: false, lidClosed: false, now: 62) == .off)
        driver.current = .needsMirror(panel: 12)
        #expect(display.update(enabled: true, lidClosed: false, now: 64) == .preparing)
        #expect(driver.panels == [12])
    }

    @Test func neverMirrorsATemporaryDefaultOrDropsTheOnlyVisibleDesktop() {
        let display = session
        let original = driver.mode
        driver.current = .sizeMismatch
        #expect(display.update(enabled: true, lidClosed: false, now: 0) == .preparing)
        #expect(driver.panels.isEmpty)
        driver.current = .needsMirror(panel: 12)
        #expect(display.update(enabled: true, lidClosed: false, now: 1) == .preparing)
        #expect(driver.panels == [12])
        driver.current = .sizeMismatch
        driver.mode = nil
        #expect(display.update(enabled: true, lidClosed: false, now: 3) == .sizeMismatch)
        #expect(driver.connected && assertion.isActive)
        driver.mode = original
        #expect(display.update(enabled: true, lidClosed: false, now: 4) == .sizeMismatch)
        #expect(!driver.connected && !assertion.isActive)
    }

    @Test func oneScreenAcrossLidChangesAndNoLeakedAssertion() {
        let display = session
        driver.current = .needsMirror(panel: 12)
        #expect(display.update(enabled: true, now: 0) == .preparing)
        #expect(driver.panels == [12])
        driver.current = .mirrored
        #expect(display.update(enabled: true, now: 2).ready)
        driver.current = .standalone
        #expect(display.update(enabled: true, now: 4).ready)
        #expect(driver.connects == 1)
        #expect(driver.connected && assertion.isActive)
        #expect(display.update(enabled: false) == .off)
        #expect(!driver.connected && !assertion.isActive)
    }

    @Test func doesNotReconfigureExternalMonitorsOrClaimUnverifiedSuccess() {
        let display = session
        driver.current = .extended
        #expect(display.update(enabled: true).needsAttention)
        driver.current = .inactive
        #expect(display.update(enabled: true) == .notDrawing)
        #expect(driver.panels.isEmpty)
    }

    @Test func boundedRecoveryAfterDisplayLoss() throws {
        let display = session
        let original = try #require(driver.mode)
        driver.current = .disconnected
        #expect(display.update(enabled: true, now: 10) == .preparing)
        driver.mode = nil
        #expect(display.update(enabled: true, now: 16) == .unavailable)
        #expect(!driver.connected)
        #expect(display.update(enabled: true, now: 20) == .unavailable)
        #expect(driver.connects == 1)
        driver.current = .standalone
        #expect(display.update(enabled: true, lidClosed: true, now: 26) == .standalone)
        #expect(driver.requested == [original, original])
        #expect(display.update(enabled: false, lidClosed: false, now: 27) == .off)
        let next = try #require(VirtualDisplaySpec(width: 1440, height: 900, pixelWidth: 1440, pixelHeight: 900))
        driver.mode = next
        #expect(display.update(enabled: true, lidClosed: false, now: 28) == .standalone)
        #expect(driver.requested == [original, original, next])
    }

    @Test func waitForMirrorConfirmationAndThrottleRetries() {
        let display = session
        driver.current = .needsMirror(panel: 22)
        #expect(display.update(enabled: true, now: 0) == .preparing)
        #expect(display.update(enabled: true, now: 5) == .mirrorFailed)
        #expect(driver.panels == [22])
        driver.result = false
        #expect(display.update(enabled: true, now: 35) == .mirrorFailed)
        #expect(driver.panels == [22, 22])
    }

    @Test func privateAPIOrConnectionFailureDoesNotHideDisplayState() {
        let display = session
        driver.available = false
        #expect(display.update(enabled: true, now: 0) == .unsupported)
        #expect(driver.connects == 0)
        driver.available = true
        driver.result = false
        #expect(display.update(enabled: true, now: 1) == .unavailable)
        #expect(display.update(enabled: true, now: 10) == .unavailable)
        #expect(driver.connects == 1)
        #expect(display.update(enabled: false) == .off)
        #expect(!assertion.isActive)
    }

    @Test func assertionFailureNeverClaimsReady() {
        let failing = DisplayAwakeAssertion(create: { _ in kIOReturnInternalError })
        let display = DisplaySession(driver: driver, assertion: failing)
        #expect(display.update(enabled: true) == .assertionFailed)
        #expect(!driver.connected)
    }
}
