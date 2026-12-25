import BenihimeCore
import CoreGraphics
import Foundation
import Testing
@testable import benihime

/// All keyboard and permission operations are fake. No event tap, system
/// keyboard setting or power command is used in these tests.
@MainActor
struct CapsLockTests {
    final class Device: CapsLockDevice {
        var value = false
        var readable = true
        var writable = true
        var delayed = false
        var writes = [Bool]()
        var reads = 0
        func read() -> Bool? { reads += 1; return readable ? value : nil }
        func set(_ value: Bool) -> Bool {
            writes.append(value)
            if writable && !delayed { self.value = value }
            return writable
        }
        func close() {}
    }

    final class Lamp: CapsLockLamp {
        var light = false
        var available = true
        func setLight(_ on: Bool) -> Bool {
            if available { light = on }
            return available
        }
        func close() {}
    }

    final class Filter: CapsLockFiltering {
        var state: CapsFilterState = .inactive
        var isActive: Bool { state == .active }
        var permission = true
        var onChange: ((Bool) -> Void)?
        var prompts = 0
        func start(prompt: Bool) {
            if prompt { prompts += 1 }
            state = permission ? .active : .permissionRequired
        }
        func stop() { state = .inactive }
    }

    private let on = CapsLockLink.Mode.linked(on: true, acceptingKey: true)
    private let off = CapsLockLink.Mode.linked(on: false, acceptingKey: true)

    @Test func menuAndKeyDriveTheSameTargetWithoutFeedback() {
        let device = Device()
        let link = CapsLockLink(device: device, filter: Filter())
        link.apply(on)
        #expect(device.value)
        #expect(link.poll() == nil)
        device.value = false
        #expect(link.poll() == false)
        link.apply(off, force: true)
        #expect(link.poll() == nil)
        device.value = true
        #expect(link.poll() == true)
        link.apply(off)
        #expect(!device.value)
        #expect(link.poll() == nil)
        #expect(device.writes == [true, false])
        for _ in 0..<100 { #expect(link.poll() == nil) }
        #expect(device.writes.count == 2)
    }

    @Test func independentLampNeverLocksTypingAndBothDirectionsRearm() {
        let device = Device()
        let lamp = Lamp()
        let link = CapsLockLink(device: device, filter: Filter(), lamp: lamp)
        link.apply(on)
        #expect(lamp.light && !device.value)
        #expect(link.directLight)
        for next in [false, true, false, true] {
            device.value = true
            #expect(link.poll() == next)
            #expect(!device.value)
            #expect(lamp.light == next)
            #expect(link.poll() == nil)
        }
        #expect(!device.writes.contains(true))
        link.apply(.disabled)
        #expect(!lamp.light && !device.value)
        #expect(link.interval == nil)
    }

    @Test func fallsBackToFilteredLatchWhenLampUnavailable() {
        let device = Device()
        let lamp = Lamp()
        lamp.available = false
        let filter = Filter()
        let link = CapsLockLink(device: device, filter: filter, lamp: lamp)
        link.apply(on)
        #expect(!link.directLight && device.value && filter.isActive)
        link.apply(.disabled)
        #expect(!device.value && !filter.isActive)
        device.value = true
        #expect(link.poll() == nil)
        #expect(device.value)
    }

    @Test func permissionFailureNeverForcesUppercaseAndGrantResynchronizes() {
        let device = Device()
        let filter = Filter()
        filter.permission = false
        let link = CapsLockLink(device: device, filter: filter)
        link.apply(on, prompt: true)
        #expect(link.permissionRequired && link.warning != nil)
        #expect(link.poll() == nil)
        #expect(filter.prompts == 1)
        #expect(device.reads == 0 && device.writes.isEmpty)
        filter.permission = true
        #expect(link.poll() == nil)
        #expect(device.value && filter.isActive && link.warning == nil)
        filter.permission = false
        filter.state = .unavailable
        #expect(link.poll() == nil)
        #expect(!device.value && link.permissionRequired)
        link.apply(.disabled)
        #expect(link.interval == nil)
    }

    @Test func autoStopPersistsAndStaleOnCannotUndoIt() throws {
        let name = "benihime.tests.stop." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults)
        let device = Device()
        let link = CapsLockLink(device: device, filter: Filter())
        for reason: StopReason in [.lowBattery, .highHeat, .sustainedHeat, .transport] {
            preferences.awake = true
            link.apply(on)
            #expect(device.value)
            preferences.stop(for: reason)
            let mode = CapsLockLink.Mode.current(enabled: preferences.capsLockLinked, active: true,
                                                  awake: preferences.awake, power: .checking,
                                                  closed: true, pendingSleep: true)
            link.apply(mode)
            #expect(!device.value && link.interval == nil)
            link.apply(.suspended)
            device.value = true
            let saved = Preferences(defaults)
            #expect(!saved.awake && saved.stopReason == reason)
            link.apply(.current(enabled: saved.capsLockLinked, active: true, awake: saved.awake,
                                power: .off, closed: false, pendingSleep: false))
            #expect(link.poll() == nil && !device.value)
            device.value = true
            #expect(link.poll(allowActivation: false) == nil && !device.value)
            device.value = true
            #expect(link.poll() == true)
        }
    }

    @Test func closedLidAndUnknownLidNeverAcceptAKey() {
        for closed: Bool? in [true, nil] {
            let device = Device()
            let link = CapsLockLink(device: device, filter: Filter())
            link.apply(.current(enabled: true, active: true, awake: true, power: .on,
                                closed: closed, pendingSleep: false))
            #expect(link.interval == nil)
            let reads = device.reads
            device.value = false
            #expect(link.poll() == nil && reads == device.reads)
            link.apply(on)
            #expect(device.value && link.interval != nil)
            #expect(link.poll() == nil)
            link.apply(.suspended)
            #expect(link.interval == nil)
            #expect(!device.value)
        }
    }

    @Test func delayedWriteAndFailedReadCannotGenerateAnExtraPress() {
        let device = Device()
        let link = CapsLockLink(device: device, filter: Filter())
        device.delayed = true
        link.apply(on)
        #expect(link.status == .verifying)
        #expect(link.poll() == nil)
        device.value = true
        #expect(link.poll() == nil)
        #expect(link.status == .ready)
        device.delayed = false
        device.readable = false
        #expect(link.poll() == nil)
        #expect(link.status == .unavailable)
        device.readable = true
        device.value = false
        #expect(link.poll() == nil && device.value)
        device.writable = false
        link.apply(off)
        #expect(link.status == .mismatch)
        #expect(link.poll() == nil)
        device.writable = true
        #expect(link.poll() == nil && !device.value)
    }

    @Test func pendingCommandAndUnknownPowerNeverArm() {
        let starting = CapsLockLink.Mode.current(enabled: true, active: true, awake: true, power: .checking,
                                                closed: false, pendingSleep: false)
        #expect(starting == .linked(on: false, acceptingKey: true))
        for power: PowerState in [.failed(enabling: true), .unknown, .external] {
            let mode = CapsLockLink.Mode.current(enabled: true, active: true, awake: true, power: power,
                                                  closed: false, pendingSleep: false)
            #expect(mode == .linked(on: false, acceptingKey: false))
        }
        #expect(CapsLockLink.Mode.current(enabled: true, active: true, awake: true, power: .on,
                                            closed: false, pendingSleep: true) == .linked(on: false, acceptingKey: false))
    }

    @Test func onlyCapsLockIsSuppressedAndNoLetterKeysAreRead() {
        let modifiers: CGEventFlags = [.maskShift, .maskCommand, .maskControl, .maskAlternate,
                                       .maskSecondaryFn, .maskNumericPad]
        #expect(CapsLockFilterPolicy.flags(modifiers.union(.maskAlphaShift)) == modifiers)
        #expect(CapsLockFilterPolicy.flags(.maskAlphaShift).isEmpty)
        #expect(CapsLockFilterPolicy.flags(modifiers) == modifiers)
        #expect(CapsLockFilterPolicy.consumes(.flagsChanged, key: 57))
        #expect(!CapsLockFilterPolicy.consumes(.flagsChanged, key: 56))
        var inspected = false
        func otherKey() -> Int64 { inspected = true; return 0 }
        // Keep the autoclosure out of #expect's argument-capturing expansion.
        let down = CapsLockFilterPolicy.consumes(.keyDown, key: otherKey())
        let up = CapsLockFilterPolicy.consumes(.keyUp, key: otherKey())
        #expect(!down && !up)
        #expect(!inspected)
    }
}
