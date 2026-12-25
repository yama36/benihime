import BenihimeCore
import Foundation
import IOKit
import IOKit.hidsystem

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

        var warning: String? {
            switch self {
            case .unavailable: return "Caps Lock を読み取れません · メニューから操作"
            case .mismatch: return "Caps Lock が一致しません · メニューから操作"
            default: return nil
            }
        }
    }

    private let device: CapsLockDevice
    private let filter: CapsLockFiltering
    private let lamp: CapsLockLamp?
    private(set) var directLight = false
    private var waitingForPermission = false
    private(set) var mode: Mode = .disabled
    private(set) var status: Status = .idle
    private var verificationAttempts = 0

    init(device: CapsLockDevice, filter: CapsLockFiltering, lamp: CapsLockLamp? = nil) {
        self.device = device
        self.filter = filter
        self.lamp = lamp
    }

    convenience init() {
        self.init(device: MacCapsLock(), filter: CapsLockFilter(), lamp: BuiltInCapsLockLamp())
    }

    var onChange: ((_ capsLockEvent: Bool) -> Void)? {
        get { filter.onChange }
        set { filter.onChange = newValue }
    }

    var permissionRequired: Bool { filter.state == .permissionRequired }
    var warning: String? { filter.state.warning ?? status.warning }

    var interval: TimeInterval? {
        guard case .linked(_, true) = mode else { return nil }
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
        verificationAttempts = 0
        let wasRunning = !waitingForPermission
        waitingForPermission = false
        switch next {
        case .disabled, .suspended:
            if wasRunning, case .linked = previous { releaseKeyboard() }
            filter.stop()
            status = .idle
        case let .linked(on, acceptingKey):
            filter.start(prompt: prompt)
            guard filter.isActive else {
                // Never switch the user's typing to uppercase while waiting
                // for permission, or leave our latch on if permission is lost.
                if wasRunning, case .linked = previous { releaseKeyboard() }
                waitingForPermission = true
                status = .idle
                return
            }
            defer {
                if !acceptingKey {
                    device.close()
                    lamp?.close()
                }
            }
            guard let current = device.read() else {
                if !on && directLight { _ = lamp?.setLight(false) }
                status = .unavailable
                return
            }
            // If the LED is writable independently, keep the actual lock OFF
            // even while the lamp is on. Otherwise use the filtered latch.
            directLight = lamp?.setLight(on) == true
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

    /// Called by a small dedicated timer. In steady state this is a single
    /// read, without any display, battery, shell command or defaults access.
    func poll(allowActivation: Bool = true) -> Bool? {
        guard case let .linked(on, true) = mode else { return nil }
        if !filter.isActive || waitingForPermission || status.warning != nil {
            apply(mode, force: true)
            return nil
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
