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
        var writes = 0
        func setLight(_ on: Bool) -> Bool {
            writes += 1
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

    final class Input: CapsLockInput {
        var result: CapsLockInputState = .active
        var state: CapsLockInputState = .inactive
        var onPress: (() -> Void)?
        var press = CapsLockPress()
        var starts = 0
        func start() { starts += 1; state = result }
        func stop() { state = .inactive; press = CapsLockPress() }
        func report(_ value: Int) {
            if press.receive(page: 0x07, usage: 0x39, value: value) { onPress?() }
        }
    }

    private let on = CapsLockLink.Mode.linked(on: true, acceptingKey: true)
    private let off = CapsLockLink.Mode.linked(on: false, acceptingKey: true)

    @Test func launchClearsThePreviousLampAndReconnectingRequiresAFreshPress() {
        let name = "benihime-keyboard-launch-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults)
        preferences.awake = true
        let device = Device()
        let lamp = Lamp()
        let input = Input()
        device.value = true
        lamp.light = true
        input.result = .unavailable(.missing)
        let link = CapsLockLink(device: device, filter: Filter(), lamp: lamp, input: input)
        var presses = 0
        link.onPress = { presses += 1 }
        preferences.beginSession()
        let startup = CapsLockLink.Mode.current(
            enabled: preferences.capsLockLinked, active: true, awake: preferences.awake,
            power: .checking, closed: false, pendingSleep: false
        )
        link.apply(startup)
        #expect(startup == off && !device.value && !lamp.light)
        #expect(link.inputState == .unavailable(.missing))
        input.result = .active
        link.retryInput()
        #expect(link.inputState == .active && link.poll() == nil)
        #expect(!lamp.light && presses == 0)
        input.report(1)
        input.report(1)
        input.report(0)
        #expect(presses == 1)
    }

    @Test(arguments: [CapsLockInputState.active, .karabiner, .permissionRequired, .unavailable(.missing)])
    func checkingInputsNeverChangesPowerAndEndsCleanly(source: CapsLockInputState) {
        let device = Device()
        let input = Input()
        input.result = source
        let filter = Filter()
        let link = CapsLockLink(device: device, filter: filter, input: input)
        link.apply(on)
        var actions = 0
        link.onPress = { actions += 1 }
        let test = CapsLockCheck(input: source, hints: .init())
        link.onTestSignal = { test.signal($0) }
        input.report(1)
        input.report(0)
        filter.onChange?(true)
        device.value = false
        #expect(link.poll() == nil && device.value)
        #expect(link.mode == on && actions == 0)
        #expect(test.signals.contains(.press) == source.listensForPress)
        #expect(test.signals.contains(.latch) && test.signals.contains(.modifier))
        // A real automatic stop may still take place during the check.
        link.apply(off)
        device.value = true
        #expect(link.poll() == nil && !device.value)
        #expect(link.mode == off)
        link.onTestSignal = nil
        if source.listensForPress {
            input.report(1)
            #expect(actions == 1)
        } else {
            device.value = true
            #expect(link.poll() == true)
        }
    }

    @Test func onlyCapsLockDownIsAnAction() {
        var press = CapsLockPress()
        let reports: [(UInt32, UInt32, Int)] = [
            (0x08, 0x02, 1), (0x08, 0x39, 1), (0x07, 0x04, 1), (0x07, 0x39, 0),
            (0x07, 0x39, 1), (0x07, 0x39, 2), (0x07, 0x04, 0), (0x07, 0x39, 1),
            (0x07, 0x39, 0), (0x07, 0x39, 1)
        ]
        let actions = reports.indices.filter { index in
            let (page, usage, value) = reports[index]
            return press.receive(page: page, usage: usage, value: value)
        }
        #expect(actions == [4, 9])
    }

    @Test(arguments: [true, false], [CapsLockInputState.active, .karabiner])
    func shortPressWithoutLatchAndLongHoldToggleExactlyOnce(lampAvailable: Bool, source: CapsLockInputState) {
        let device = Device()
        let lamp = Lamp()
        lamp.available = lampAvailable
        let directLight = lampAvailable && source == .active
        let input = Input()
        input.result = source
        let link = CapsLockLink(device: device, filter: Filter(), lamp: lamp, input: input)
        var requested = false
        var actions = [Bool]()
        link.onPress = {
            requested.toggle()
            actions.append(requested)
            link.apply(requested ? self.on : self.off)
        }
        defer { link.onPress = nil }
        link.apply(off)
        #expect(link.inputState == source && link.directLight == directLight)
        // No flagsChanged or change in the latch for either short press.
        input.report(1)
        input.report(0)
        #expect(actions == [true])
        #expect(directLight ? lamp.light : device.value)
        input.report(1)
        #expect(actions == [true, false])
        #expect(!device.value && !lamp.light)
        // Delayed modifier event and held-down reports for the same press.
        device.value = true
        #expect(link.poll() == nil)
        #expect(!device.value && !lamp.light)
        for _ in 0..<20 { input.report(1) }
        input.report(0)
        #expect(actions == [true, false])
        input.report(1)
        input.report(0)
        #expect(actions == [true, false, true])
        #expect(directLight ? lamp.light : device.value)
        device.value.toggle()
        #expect(link.poll() == nil)
        #expect(directLight ? !device.value && lamp.light : device.value)
        #expect(actions == [true, false, true])
        if source == .karabiner { #expect(lamp.writes == 0) }
    }

    @Test func reconnectReleasesThePreviousKeyAndRestoresTheLampWithoutToggling() {
        let device = Device()
        let input = Input()
        let lamp = Lamp()
        let link = CapsLockLink(device: device, filter: Filter(), lamp: lamp, input: input)
        var presses = 0
        link.onPress = { presses += 1 }
        link.apply(on)
        input.report(1)
        #expect(presses == 1 && link.directLight && lamp.light && !device.value)
        input.result = .karabiner
        let writes = lamp.writes
        link.retryInput(reconnect: true)
        #expect(link.inputState == .karabiner && !link.directLight && device.value)
        #expect(lamp.writes == writes && link.mode == on && presses == 1)
        input.report(1)
        input.report(0)
        #expect(presses == 2)
        input.state = .unavailable(.disconnected)
        input.result = .active
        #expect(link.poll() == nil && link.inputState == .active)
        #expect(link.directLight && lamp.light && !device.value && presses == 2)
        input.state = .unavailable(.disconnected)
        input.result = .unavailable(.occupied)
        #expect(link.poll() == nil && link.inputState == .unavailable(.occupied))
        let starts = input.starts
        for _ in 0..<20 { #expect(link.poll() == nil) }
        #expect(input.starts == starts && presses == 2)
        link.apply(.suspended)
        link.retryInput(reconnect: true)
        #expect(input.state == .inactive && input.starts == starts)
    }

    @Test func lampFailureDoesNotDisableThePhysicalButton() {
        let device = Device()
        let input = Input()
        let link = CapsLockLink(device: device, filter: Filter(), input: input)
        var count = 0
        link.onPress = { count += 1 }
        device.readable = false
        link.apply(off)
        #expect(link.status == .unavailable && link.warning != nil)
        input.report(1)
        input.report(0)
        device.readable = true
        device.writable = false
        link.apply(on)
        #expect(link.status == .mismatch && link.warning != nil)
        input.report(1)
        #expect(count == 2)
    }

    @Test(arguments: [CapsLockInputState.active, .karabiner])
    func modifierFirstWaitsForPressAndNeverTogglesTwice(source: CapsLockInputState) {
        let device = Device()
        let input = Input()
        input.result = source
        let link = CapsLockLink(device: device, filter: Filter(), input: input)
        var actions = 0
        link.onPress = { actions += 1 }
        link.apply(off)
        device.value = true
        #expect(link.poll(keyEvent: true) == nil && link.interval == 0.15)
        input.report(1)
        input.report(0)
        #expect(link.poll() == nil && actions == 1)
        link.apply(on)
        device.value = false
        #expect(link.poll(keyEvent: true) == nil && device.value)
        #expect(link.poll() == nil && actions == 1)
    }

    @Test(arguments: [CapsLockInputState.active, .karabiner])
    func virtualKeyboardFallbackNeedsAnEventAndCancelsOnAutoOff(source: CapsLockInputState) {
        let device = Device()
        let input = Input()
        input.result = source
        let link = CapsLockLink(device: device, filter: Filter(), input: input)
        link.apply(off)
        device.value = true
        #expect(link.poll() == nil && !device.value)
        device.value = true
        #expect(link.poll(keyEvent: true) == nil)
        #expect(link.poll() == true && link.interval == 1)
        device.value = false
        #expect(link.poll(keyEvent: true) == nil)
        #expect(link.poll() == false)
        device.value = true
        #expect(link.poll(keyEvent: true) == nil)
        link.apply(off, force: true)
        #expect(link.poll(allowActivation: false) == nil && !device.value)
        device.value = true
        #expect(link.poll(keyEvent: true) == nil)
        #expect(link.poll(allowActivation: false) == nil && !device.value)
    }

    @Test(arguments: [CapsLockInputState.active, .karabiner])
    func noInputWithoutFilterOrWhileLidClosedAndNoRearmAfterStop(source: CapsLockInputState) {
        let device = Device()
        let input = Input()
        input.result = source
        let filter = Filter()
        filter.permission = false
        let link = CapsLockLink(device: device, filter: filter, input: input)
        var actions = 0
        link.onPress = { actions += 1 }
        link.apply(on, prompt: true)
        input.onPress?()
        #expect(input.starts == 0 && link.permissionRequired)
        filter.permission = true
        #expect(link.poll() == nil)
        #expect(input.state == source)
        for mode: CapsLockLink.Mode in [.linked(on: true, acceptingKey: false), .suspended, .disabled] {
            link.apply(mode)
            #expect(link.interval == nil && input.state == .inactive)
            input.onPress?()
            link.retryInput()
            #expect(input.state == .inactive)
            link.apply(on)
        }
        link.apply(off)
        device.value = true
        #expect(link.poll(allowActivation: true) == nil)
        #expect(!device.value && actions == 0)
        input.report(1)
        #expect(actions == 1)
        filter.permission = false
        filter.state = .unavailable
        input.onPress?()
        #expect(link.poll() == nil)
        #expect(input.state == .inactive && actions == 1)
    }

    @Test(arguments: [CapsLockInputState.permissionRequired, .unavailable(.missing)])
    func modifierFallbackAndGrantWithoutRestart(result: CapsLockInputState) {
        let input = Input()
        input.result = result
        let device = Device()
        let link = CapsLockLink(device: device, filter: Filter(), input: input)
        link.apply(off)
        #expect(link.inputState == result)
        for _ in 0..<20 { #expect(link.poll() == nil) }
        #expect(input.starts == 1)
        device.value = true
        #expect(link.poll() == true)
        input.result = .active
        link.retryInput()
        #expect(link.inputState == .active && device.value)
        device.value = false
        #expect(link.poll() == nil && device.value)
        input.result = .permissionRequired
        link.retryInput()
        device.value = false
        #expect(link.poll() == false)
    }

    @Test func grantingInputAccessArmsTheKeyWithoutReopeningTheMenuOrChangingPower() {
        let input = Input()
        input.result = .permissionRequired
        let device = Device()
        let link = CapsLockLink(device: device, filter: Filter(), input: input)
        var actions = 0
        link.onPress = { actions += 1 }
        link.apply(off)
        link.watchInputPermission(at: 10)
        let initial = input.starts
        #expect(link.poll(now: 12) == nil && input.starts == initial)
        #expect(link.poll(now: 13) == nil && input.starts == initial + 1)
        input.result = .active
        #expect(link.poll(now: 15) == nil && link.inputState == .permissionRequired)
        // A stale light when permission arrives must not be taken for a press.
        device.value = true
        #expect(link.poll(now: 16) == nil && link.inputState == .active)
        #expect(!device.value && link.mode == off && actions == 0)
        let afterGrant = input.starts
        #expect(link.poll(now: 20) == nil && input.starts == afterGrant)
        input.report(1)
        input.report(1)
        input.report(0)
        #expect(actions == 1)
    }

    @Test func requestRetriesExpireAndNeverSurviveSuspensionOrLossOfAccessibility() {
        let input = Input()
        input.result = .permissionRequired
        let filter = Filter()
        let link = CapsLockLink(device: Device(), filter: filter, input: input)
        link.apply(off)
        link.watchInputPermission(at: 0)
        let initial = input.starts
        for t in 1...180 { #expect(link.poll(now: Double(t)) == nil) }
        #expect(input.starts == initial + 20)
        for mode: CapsLockLink.Mode in [.linked(on: false, acceptingKey: false), .suspended, .disabled] {
            link.watchInputPermission(at: 200)
            link.apply(mode)
            #expect(link.interval == nil)
            link.apply(off)
            let starts = input.starts
            #expect(link.poll(now: 210) == nil && input.starts == starts)
        }
        link.watchInputPermission(at: 300)
        filter.permission = false
        filter.state = .unavailable
        #expect(link.poll(now: 305) == nil && input.state == .inactive)
        filter.permission = true
        #expect(link.poll(now: 306) == nil && link.inputState == .permissionRequired)
        let starts = input.starts
        #expect(link.poll(now: 320) == nil && input.starts == starts)
    }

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
