import CoreGraphics
import Foundation
import IOKit.pwr_mgt
import Testing
@testable import BenihimeCore

struct PanelSessionTests {
    // The virtual display is 42. The physical panel is 7. All mutations
    // are recorded so tests check the actual targets and order of calls.
    private final class Book: DisplayDriver, PanelDriver {
        let name = "benihime-panel-test-\(UUID().uuidString)"
        lazy var defaults = UserDefaults(suiteName: name)!
        var saved: Float? { (defaults.object(forKey: "SavedPanelBrightness") as? NSNumber)?.floatValue }
        var events: [String] = []
        var available = true
        var connected = false
        var virtualID: CGDirectDisplayID? { connected ? 42 : nil }
        var video: DisplayRoute = .mirrored
        var panel: PanelSnapshot = .present(id: 7, asleep: false, canDisable: true)
        var value: Float? = 0.625
        var acceptsMirror = true
        var acceptsDisable = true
        var acceptsEnable = true
        var honorsDisable = true
        var acceptsBrightness = true
        var honorsBrightness = true
        var backupAtFirstZero: Float?
        var creates = 0
        var releases = 0

        func currentPanelMode() -> VirtualDisplaySpec? {
            VirtualDisplaySpec(width: 1470, height: 956, pixelWidth: 2940, pixelHeight: 1912)
        }
        func connect(matching mode: VirtualDisplaySpec) -> Bool {
            events.append("connect")
            connected = true
            return true
        }
        func route() -> DisplayRoute { video }
        func mirror(panel: CGDirectDisplayID) -> Bool { events.append("mirror \(panel)"); return acceptsMirror }
        func disconnect() {
            if connected { events.append("disconnect") }
            connected = false
        }

        func snapshot(virtual: CGDirectDisplayID?) -> PanelSnapshot {
            if let virtual { #expect(virtual == 42 && connected) }
            return panel
        }

        func disable(_ id: CGDirectDisplayID, keeping virtual: CGDirectDisplayID) -> Bool {
            events.append("disable \(id) keeping \(virtual)")
            if acceptsDisable && honorsDisable {
                panel = .absent
                video = .standalone
            }
            return acceptsDisable
        }

        func enable(_ id: CGDirectDisplayID) -> Bool {
            events.append("enable \(id)")
            if acceptsEnable {
                panel = .present(id: 7, asleep: false, canDisable: true)
                video = .mirrored
            }
            return acceptsEnable
        }

        func brightness(_ id: CGDirectDisplayID) -> Float? { value }

        func setBrightness(_ target: Float, on id: CGDirectDisplayID, keeping virtual: CGDirectDisplayID?) -> Bool {
            #expect(target == 0 ? virtual == 42 : virtual == nil)
            events.append("set \(id) to \(target)")
            if target == 0 && backupAtFirstZero == nil { backupAtFirstZero = saved }
            if acceptsBrightness && honorsBrightness { value = target }
            return acceptsBrightness
        }

        func session() -> DisplaySession {
            let assertion = DisplayAwakeAssertion(create: {
                self.creates += 1
                $0.pointee = 23
                return kIOReturnSuccess
            }, release: { _ in
                self.releases += 1
                return kIOReturnSuccess
            })
            return DisplaySession(driver: self, assertion: assertion, panel: PanelSession(driver: self, defaults: defaults))
        }

        deinit { defaults.removePersistentDomain(forName: name) }
    }

    private let book = Book()

    @Test func selectsOnlyOneBuiltInPanelAndRequiresOurVirtualSourceToDisable() {
        let virtual = PanelSnapshot.Output(id: 42, builtIn: false, asleep: false, mirrorSource: 0)
        let mirror = PanelSnapshot.Output(id: 7, builtIn: true, asleep: false, mirrorSource: 42)
        let external = PanelSnapshot.Output(id: 19, builtIn: false, asleep: false, mirrorSource: 42)
        let other = PanelSnapshot.Output(id: 11, builtIn: true, asleep: false, mirrorSource: 0)
        let safe = PanelSnapshot.present(id: 7, asleep: false, canDisable: true)
        #expect(PanelSnapshot.identify([virtual, mirror], keeping: 42) == safe)
        #expect(PanelSnapshot.identify([mirror, virtual], keeping: 42) == safe)
        #expect(PanelSnapshot.identify([external, virtual], keeping: 42) == .absent)
        #expect(PanelSnapshot.identify([mirror, virtual, other], keeping: 42) == .unknown)
        #expect(PanelSnapshot.identify([mirror, virtual, external], keeping: 42) ==
            .present(id: 7, asleep: false, canDisable: false))
        #expect(PanelSnapshot.identify([other, virtual], keeping: 42) ==
            .present(id: 11, asleep: false, canDisable: false))
        #expect(PanelSnapshot.identify([mirror, virtual], keeping: nil) ==
            .present(id: 7, asleep: false, canDisable: false))
    }

    @Test func missingSleepingAndReversedVirtualRoutesCannotSelectAPanel() {
        let panel = PanelSnapshot.Output(id: 7, builtIn: true, asleep: false, mirrorSource: 0)
        let reversed = PanelSnapshot.Output(id: 42, builtIn: false, asleep: false, mirrorSource: 7)
        let sleeping = PanelSnapshot.Output(id: 42, builtIn: false, asleep: true, mirrorSource: 0)
        #expect(PanelSnapshot.identify([panel], keeping: 42) == .unknown)
        #expect(PanelSnapshot.identify([panel], keeping: 7) == .unknown)
        #expect(PanelSnapshot.identify([reversed, panel], keeping: 42) == .unknown)
        #expect(PanelSnapshot.identify([sleeping, panel], keeping: 42) == .unknown)
        #expect(PanelSnapshot.identify([], keeping: nil) == .unknown)
    }

    @Test func closingAndReopeningLeavesVirtualDisplayAndAssertionIntact() {
        let session = book.session()
        session.update(enabled: true, lidClosed: false, now: 0)
        session.update(enabled: true, lidClosed: true, now: 1)
        #expect(session.panelState == .switching)
        for second in 2...50 {
            session.update(enabled: true, lidClosed: true, now: Double(second))
            #expect(session.state == .standalone && session.panelState == .disabled)
        }
        session.update(enabled: true, lidClosed: false, now: 51)
        #expect(session.panelState == .normal && session.state == .mirrored)
        #expect(book.events == ["connect", "disable 7 keeping 42", "enable 7"])
        #expect(book.creates == 1 && book.releases == 0 && book.connected)
        #expect(book.saved == nil)
        session.update(enabled: true, lidClosed: true, now: 52)
        session.update(enabled: false, lidClosed: true, now: 53)
        #expect(book.events.suffix(3) == ["disable 7 keeping 42", "enable 7", "disconnect"])
        #expect(book.releases == 1)
    }

    @Test func unexpectedSizeRestoresThePanelBeforeReleasingTheLastDesktop() {
        let session = book.session()
        session.update(enabled: true, lidClosed: false, now: 0)
        session.update(enabled: true, lidClosed: true, now: 1)
        book.video = .sizeMismatch
        session.update(enabled: true, lidClosed: true, now: 2)
        #expect(session.state == .sizeMismatch && book.connected)
        #expect(book.events == ["connect", "disable 7 keeping 42", "enable 7"])
        session.update(enabled: true, lidClosed: false, now: 4)
        #expect(!book.connected && book.events.last == "disconnect" && book.releases == 1)
    }

    @Test func alreadyOffAndUnknownTopologyNeverTriggerPanelWrites() {
        let session = book.session()
        book.video = .standalone
        book.panel = .absent
        session.update(enabled: true, lidClosed: true)
        #expect(session.panelState == .systemOff)
        book.panel = .present(id: 7, asleep: true, canDisable: false)
        session.update(enabled: true, lidClosed: true)
        #expect(session.panelState == .systemOff)
        book.panel = .unknown
        session.update(enabled: true, lidClosed: true)
        #expect(session.panelState == .unverified)
        book.panel = .present(id: 7, asleep: false, canDisable: true)
        session.update(enabled: true, lidClosed: false)
        #expect(session.panelState == .normal)
        #expect(book.events == ["connect"])
    }

    @Test func lossOfVirtualOrSensorRestoresButNeverDisablesAgainInSameCycle() {
        let session = book.session()
        book.video = .inactive
        session.update(enabled: true, lidClosed: true, now: 0)
        #expect(book.events == ["connect"])
        book.video = .mirrored
        session.update(enabled: true, lidClosed: true, now: 1)
        book.video = .inactive
        session.update(enabled: true, lidClosed: true, now: 2)
        #expect(book.events.last == "enable 7")
        session.update(enabled: true, lidClosed: true, now: 3)
        #expect(book.value == 0)
        session.update(enabled: true, lidClosed: nil, now: 4)
        #expect(book.value == 0.625 && session.panelState == .sensorUnknown)
        #expect(book.events.filter { $0.hasPrefix("disable") }.count == 1)
    }

    @Test func fallbackPersistsBeforeZeroAndRestoresOriginalAcrossRestartAndDrift() {
        book.acceptsDisable = false
        let session = book.session()
        session.update(enabled: true, lidClosed: true)
        #expect(session.panelState == .brightnessZero)
        #expect(book.backupAtFirstZero == 0.625 && book.value == 0)
        book.value = 0.15
        session.update(enabled: true, lidClosed: true)
        #expect(book.value == 0 && book.saved == 0.625)
        let restarted = book.session()
        restarted.update(enabled: true, lidClosed: true)
        restarted.update(enabled: true, lidClosed: false)
        #expect(book.events == ["connect", "disable 7 keeping 42", "set 7 to 0.0", "set 7 to 0.0", "set 7 to 0.625"])
        #expect(book.value == 0.625 && book.saved == nil)
    }

    @Test func externalScreenAndUnconfirmedDisableUseOnlyPanelBrightness() {
        book.video = .extended
        book.panel = .present(id: 7, asleep: false, canDisable: false)
        let session = book.session()
        session.update(enabled: true, lidClosed: true)
        #expect(book.events == ["connect", "set 7 to 0.0"])
        session.update(enabled: false, lidClosed: true)
        #expect(book.events.suffix(2) == ["set 7 to 0.625", "disconnect"])
        book.panel = .present(id: 7, asleep: false, canDisable: true)
        book.video = .mirrored
        book.honorsDisable = false
        session.update(enabled: true, lidClosed: true, now: 1)
        session.update(enabled: true, lidClosed: true, now: 2)
        #expect(session.panelState == .switching)
        session.update(enabled: true, lidClosed: true, now: 3)
        #expect(session.panelState == .brightnessZero)
        #expect(book.events.suffix(2) == ["disable 7 keeping 42", "set 7 to 0.0"])
    }

    @Test func mirrorFailureDoesNotInterruptDimmingButLostVideoDoes() {
        let session = book.session()
        book.video = .needsMirror(panel: 7)
        book.panel = .present(id: 7, asleep: false, canDisable: false)
        book.acceptsMirror = false
        session.update(enabled: true, lidClosed: true, now: 0)
        #expect(session.state == .mirrorFailed && session.panelState == .brightnessZero)
        session.update(enabled: true, lidClosed: true, now: 1)
        #expect(book.events == ["connect", "mirror 7", "set 7 to 0.0"])
        book.video = .disconnected
        session.update(enabled: true, lidClosed: true, now: 2)
        #expect(session.state == .preparing && book.value == 0.625 && book.saved == nil)
    }

    @Test func pendingDetachIsNotUndoneByAutomaticMirroring() {
        let session = book.session()
        book.honorsDisable = false
        session.update(enabled: true, lidClosed: true, now: 1)
        book.video = .needsMirror(panel: 7)
        book.panel = .present(id: 7, asleep: false, canDisable: false)
        session.update(enabled: true, lidClosed: true, now: 2)
        #expect(book.events == ["connect", "disable 7 keeping 42"])
        #expect(session.panelState == .switching)
        book.video = .standalone
        book.panel = .absent
        session.update(enabled: true, lidClosed: true, now: 3)
        #expect(session.state == .standalone && session.panelState == .disabled)
        #expect(book.value == 0.625)
    }

    @Test func verifiesWriteAndKeepsBackupUntilRecoverySucceeds() {
        let session = book.session()
        book.acceptsDisable = false
        book.honorsBrightness = false
        session.update(enabled: true, lidClosed: true)
        #expect(session.panelState == .unverified && book.value == 0.625)
        book.honorsBrightness = true
        session.update(enabled: true, lidClosed: true)
        #expect(book.value == 0)
        book.acceptsBrightness = false
        session.update(enabled: false, lidClosed: false)
        #expect(session.panelState == .restoreFailed && book.saved == 0.625)
        book.acceptsBrightness = true
        let restarted = book.session()
        restarted.update(enabled: false, lidClosed: false)
        #expect(restarted.panelState == .normal && book.saved == nil && book.value == 0.625)
    }

    @Test func disabledPanelRetriesOnReopenAndDoesNotLoseItsIdentity() {
        let session = book.session()
        book.acceptsEnable = false
        session.update(enabled: true, lidClosed: true, now: 0)
        session.update(enabled: true, lidClosed: false, now: 3)
        #expect(session.panelState == .restoreFailed)
        session.update(enabled: true, lidClosed: false, now: 4)
        book.acceptsEnable = true
        session.update(enabled: true, lidClosed: false, now: 5)
        #expect(session.panelState == .normal)
        #expect(book.events == ["connect", "disable 7 keeping 42", "enable 7", "enable 7"])
    }

    @Test func unavailableInvalidAndAlreadyZeroBrightnessHaveNoSideEffects() {
        let session = book.session()
        book.acceptsDisable = false
        for value: Float? in [nil, .nan, .infinity, -0.1, 1.1] {
            book.value = value
            session.update(enabled: true, lidClosed: true)
            #expect(session.panelState == .unverified && book.saved == nil)
        }
        book.value = 0
        session.update(enabled: true, lidClosed: true)
        #expect(session.panelState == .brightnessZero)
        session.update(enabled: true, lidClosed: false)
        #expect(book.value == 0 && book.saved == nil)
        #expect(book.events == ["connect", "disable 7 keeping 42"])
    }
}
