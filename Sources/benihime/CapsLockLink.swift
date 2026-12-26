import BenihimeCore
import Foundation
import IOKit
import IOKit.hidsystem

enum CapsLockWarning: String, CaseIterable {
    case accessibility = "専用キーにはアクセシビリティの許可が必要です"
    case filter = "Caps Lock の専用キー設定を確認できません"
    case unreadable = "Caps Lock を読み取れません"
    case mismatch = "Caps Lock が一致しません"
    case lamp = "Caps Lock のランプを確認できません"
}

/// Only the Caps Lock latch is accessed. No input events, key codes or text.
protocol CapsLockDevice: AnyObject {
    func read() -> Bool?
    func set(_ value: Bool) -> Bool
    func close()
}

/// Reuse a parameter connection, as in Capsomnia's CapsLockControl.swift.
/// All access is serialized by the main actor. No privileged helper is used.
final class MacCapsLock: CapsLockDevice {
    private var connection: io_connect_t = 0

    private func connect() -> Bool {
        if connection != 0 { return true }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        var handle: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &handle) == KERN_SUCCESS,
              handle != 0 else { return false }
        connection = handle
        return true
    }

    func read() -> Bool? {
        var value = false
        guard connect(),
              IOHIDGetModifierLockState(connection, Int32(kIOHIDCapsLockState), &value) == KERN_SUCCESS else {
            close()
            return nil
        }
        return value
    }

    func set(_ value: Bool) -> Bool {
        guard connect(),
              IOHIDSetModifierLockState(connection, Int32(kIOHIDCapsLockState), value) == KERN_SUCCESS else {
            close()
            return false
        }
        return true
    }

    func close() {
        if connection != 0 { IOServiceClose(connection) }
        connection = 0
    }

    deinit { close() }
}

@MainActor
final class CapsLockLink {
    enum Mode: Equatable {
        case disabled, suspended
        case linked(on: Bool, acceptingKey: Bool)

        static func current(
            enabled: Bool, active: Bool, awake: Bool, power: PowerState,
            closed: Bool?, pendingSleep: Bool
        ) -> Self {
            guard enabled else { return .disabled }
            guard active else { return .suspended }
            // An OFF request always wins, even if the last ON is still in flight.
            let on = awake && !pendingSleep && power == .on
            return .linked(on: on, acceptingKey: closed == false && !pendingSleep && !power.needsAttention)
        }
    }

    enum Status: Equatable {
        case idle, verifying, ready, unavailable, mismatch

        var warning: CapsLockWarning? {
            switch self {
            case .unavailable: return .unreadable
            case .mismatch: return .mismatch
            default: return nil
            }
        }
    }

    private let device: CapsLockDevice
    private let filter: CapsLockFiltering
    private let lamp: CapsLockLamp?
    private let input: CapsLockInput?
    var onPress: (() -> Void)?
    var onChange: ((_ capsLockEvent: Bool) -> Void)?
    var onTestSignal: ((CapsLockSignal) -> Void)?
    private(set) var directLight = false
    private var waitingForPermission = false
    private var inputAccessCheck: (next: TimeInterval, deadline: TimeInterval)?
    private(set) var mode: Mode = .disabled
    private(set) var status: Status = .idle
    private var verificationAttempts = 0
    private var receivedPress = false
    private var pendingModifier = false

    init(device: CapsLockDevice, filter: CapsLockFiltering, lamp: CapsLockLamp? = nil,
         input: CapsLockInput? = nil) {
        self.device = device
        self.filter = filter
        self.lamp = lamp
        self.input = input
        filter.onChange = { [weak self] changed in
            if changed { self?.onTestSignal?(.modifier) }
            self?.onChange?(changed)
        }
        input?.onPress = { [weak self] in
            guard let self, case .linked(_, true) = self.mode,
                  self.filter.isActive, self.inputState.listensForPress else { return }
            self.receivedPress = true
            self.pendingModifier = false
            if let observe = self.onTestSignal { observe(.press); return }
            // A down report works even when the native lock never
            // changes, or when the LED cannot be read or written.
            self.onPress?()
        }
    }

    convenience init() {
        self.init(device: MacCapsLock(), filter: CapsLockFilter(), lamp: BuiltInCapsLockLamp(),
                  input: BuiltInCapsLockInput())
    }

    var permissionRequired: Bool { filter.state == .permissionRequired }
    var inputState: CapsLockInputState { input?.state ?? .inactive }
    var warning: CapsLockWarning? {
        if let warning = filter.state.warning { return warning }
        if inputState.listensForPress, status.warning != nil {
            return .lamp
        }
        return status.warning
    }

    var inputDescription: String? {
        switch inputState {
        case .active: return "Caps Lock　短押しで切替"
        case .karabiner: return "Caps Lock　Karabiner 経由"
        case .permissionRequired: return "Caps Lock　長押しのみ · 入力監視が未許可"
        case .unavailable(let issue): return "Caps Lock　長押しのみ · " + issue.description
        case .inactive: return nil
        }
    }

    /// Recheck the optional input permission when the menu is opened.
    /// Never continuously scan keyboards while waiting for the user.
    func retryInput(reconnect: Bool = false) {
        guard case .linked(_, true) = mode, filter.isActive, let input else { return }
        if reconnect {
            stopInput()
            apply(mode, force: true)
            return
        }
        let previous = input.state
        input.start()
        if input.state != previous {
            receivedPress = false
            apply(mode, force: true)
        }
    }

    /// Only follow an explicit request. Reuse the open-lid timer and stop
    /// after a minute. Opening the menu will still recheck at any time.
    func watchInputPermission(at now: TimeInterval) {
        retryInput()
        guard case .linked(_, true) = mode, filter.isActive, inputState == .permissionRequired else { return }
        inputAccessCheck = (now + 3, now + 60)
    }

    var interval: TimeInterval? {
        guard case .linked(_, true) = mode else { return nil }
        if pendingModifier { return 0.15 }
        switch status {
        case .ready: return 1
        case .verifying: return 0.1
        case .unavailable, .mismatch: return 5
        case .idle: return waitingForPermission ? 3 : nil
        }
    }

    private func releaseKeyboard() {
        if device.read() == true { _ = device.set(false) }
        if directLight { _ = lamp?.setLight(false) }
        directLight = false
        lamp?.close()
        device.close()
    }

    /// Startup, wake, menu commands and automatic stops drive the lamp first.
    /// Only a subsequent edge from a confirmed baseline is a new key action.
    func apply(_ next: Mode, force: Bool = false, prompt: Bool = false) {
        if next == mode && !force && !prompt && !waitingForPermission {
            guard case .linked = mode, !filter.isActive else { return }
        }
        let previous = mode
        mode = next
        pendingModifier = false
        verificationAttempts = 0
        let wasRunning = !waitingForPermission
        waitingForPermission = false
        switch next {
        case .disabled, .suspended:
            stopInput()
            if wasRunning, case .linked = previous { releaseKeyboard() }
            filter.stop()
            status = .idle
        case let .linked(on, acceptingKey):
            filter.start(prompt: prompt)
            guard filter.isActive else {
                stopInput()
                // Never switch the user's typing to uppercase while waiting
                // for permission, or leave our latch on if permission is lost.
                if wasRunning, case .linked = previous { releaseKeyboard() }
                waitingForPermission = true
                status = .idle
                return
            }
            if acceptingKey {
                input?.start()
                if !inputState.listensForPress { receivedPress = false }
                if inputState != .permissionRequired { inputAccessCheck = nil }
            } else {
                stopInput()
            }
            defer {
                if !acceptingKey {
                    device.close()
                    lamp?.close()
                }
            }
            // If the LED is writable independently, keep the actual lock OFF
            // even while the lamp is on. Let Karabiner mirror the filtered
            // macOS latch when it owns the physical keyboard.
            let current = device.read()
            if inputState == .karabiner { lamp?.close() }
            directLight = inputState != .karabiner && lamp?.setLight(on) == true
            guard let current else { status = .unavailable; return }
            let target = on && !directLight
            guard current != target else { status = .ready; return }
            guard device.set(target) else { status = .mismatch; return }
            // Changing the native latch can reset the LED on the same device.
            if directLight && lamp?.setLight(on) != true { status = .mismatch; return }
            guard let actual = device.read() else { status = .unavailable; return }
            if actual == target { status = .ready }
            else { status = acceptingKey ? .verifying : .mismatch }
        }
    }

    private func stopInput() {
        inputAccessCheck = nil
        input?.stop()
        receivedPress = false
    }

    /// Called by a small dedicated timer. In steady state this is a single
    /// read, without any display, battery, shell command or defaults access.
    func poll(keyEvent: Bool = false, allowActivation: Bool = true,
              now: @autoclosure () -> TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool? {
        guard case let .linked(on, true) = mode else { return nil }
        let awaitingPress = pendingModifier
        pendingModifier = false
        if !filter.isActive || waitingForPermission || status.warning != nil {
            apply(mode, force: true)
            return nil
        }
        // One retry per removal notification. Never rescan on every poll
        // while the keyboard is occupied or permission is missing.
        if inputState.issue == .disconnected && onTestSignal == nil {
            retryInput(reconnect: true)
            return nil
        }
        if let check = inputAccessCheck, !keyEvent, onTestSignal == nil {
            let instant = now()
            if instant > check.deadline {
                inputAccessCheck = nil
            } else if instant >= check.next {
                inputAccessCheck?.next = instant + 3
                retryInput()
                // A newly opened input device just established its baseline.
                if inputState != .permissionRequired { return nil }
            }
        }
        guard let current = device.read() else { status = .unavailable; return nil }
        if current == (on && !directLight) {
            status = .ready
            return nil
        }
        if status == .verifying {
            verificationAttempts += 1
            if verificationAttempts >= 3 { status = .mismatch }
            return nil
        }
        guard status == .ready else { return nil }
        // An exclusive remapper can leave the device open but forward only
        // virtual Caps Lock events. Let an actual down report arrive first.
        // A timer-only state change never starts this fallback.
        let unconfirmed = inputState.listensForPress && !receivedPress && onTestSignal == nil
        if unconfirmed && keyEvent {
            pendingModifier = true
            return nil
        }
        if onTestSignal != nil || (inputState.listensForPress && !(unconfirmed && awaitingPress)) {
            // A long hold can change the OS latch after the physical down
            // already toggled benihime. Repair the light without toggling.
            onTestSignal?(.latch)
            apply(mode, force: true)
            return nil
        }
        let next = !on
        if next && !allowActivation {
            // A late system change or keyboard reconnection after auto-off
            // must not be interpreted as the user requesting a restart.
            apply(mode, force: true)
            return nil
        }
        if directLight {
            // Every physical press starts from the neutral native lock.
            apply(.linked(on: next, acceptingKey: true), force: true)
        } else {
            mode = .linked(on: next, acceptingKey: true)
        }
        return next
    }
}
