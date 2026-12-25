import CoreGraphics
import IOKit.pwr_mgt
import Testing
@testable import BenihimeCore

struct DisplaySessionTests {
    private final class Driver: DisplayDriver {
        var available = true
        var connected = false
        var virtualID: CGDirectDisplayID? { connected ? 42 : nil }
        var result = true
        var connects = 0
        var panels: [CGDirectDisplayID] = []
        var current: DisplayRoute = .standalone
        func connect() -> Bool { connects += 1; connected = result; return result }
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
    func prefersThirtyHertzAndOnlyFallsBackAtTheSameSize(accepted: Double) {
        var attempts: [Double] = []
        let result = VirtualDisplaySpec.make { width, height, rate -> Double? in
            #expect(width == 1280 && height == 800)
            attempts.append(rate)
            return accepted == rate ? rate : nil
        }
        #expect(attempts == (accepted == 30 ? [30] : [30, 60]))
        #expect(result == (accepted == 0 ? nil : accepted))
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

    @Test func boundedRecoveryAfterDisplayLoss() {
        let display = session
        driver.current = .disconnected
        #expect(display.update(enabled: true, now: 10) == .preparing)
        #expect(display.update(enabled: true, now: 16) == .unavailable)
        #expect(!driver.connected)
        #expect(display.update(enabled: true, now: 20) == .unavailable)
        #expect(driver.connects == 1)
        driver.current = .standalone
        #expect(display.update(enabled: true, now: 26) == .standalone)
        #expect(driver.connects == 2)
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
