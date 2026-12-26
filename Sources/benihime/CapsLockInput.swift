import Foundation
import IOKit.hid

enum CapsLockInputState: Equatable {
    case inactive, active, karabiner, permissionRequired, unavailable(KeyboardIssue)

    var listensForPress: Bool { self == .active || self == .karabiner }

    var setupTitle: String? {
        switch self {
        case .karabiner, .unavailable(.karabinerUnavailable): return "Karabiner との連携…"
        case .permissionRequired: return "短押しを有効にする…"
        case .unavailable: return "短押しの接続を確認…"
        case .active, .inactive: return nil
        }
    }

    var issue: KeyboardIssue? {
        if case let .unavailable(issue) = self { return issue }
        return nil
    }
}

protocol CapsLockInput: AnyObject {
    var state: CapsLockInputState { get }
    var onPress: (() -> Void)? { get set }
    func start()
    func stop()
}

/// A single Caps Lock key. An LED write (page 8), unrelated input or a
/// repeated down report while held must never count as a second press.
struct CapsLockPress {
    static let page: UInt32 = 0x07
    static let usage: UInt32 = 0x39
    private var down = false

    mutating func receive(page: UInt32, usage: UInt32, value: Int) -> Bool {
        guard page == Self.page, usage == Self.usage else { return false }
        if value == 0 { down = false }
        guard value == 1, !down else { return false }
        down = true
        return true
    }
}

/// Adapted from Capsomnia's HIDCapsLockMonitor (MIT). Subscribe only to the
/// Caps Lock element of one keyboard, never to whole HID reports.
final class BuiltInCapsLockInput: CapsLockInput {
    private(set) var state: CapsLockInputState = .inactive
    var onPress: (() -> Void)?
    private var device: IOHIDDevice?
    private var press = CapsLockPress()
    private var started: UInt64 = 0

    static func requestAccess() {
        // Called only by the explicit menu command, never in a retry loop.
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    func start() {
        guard BuiltInKeyboard.permitted else {
            stop()
            state = .permissionRequired
            return
        }
        guard !state.listensForPress else { return }
        stop()
        let keyboard: IOHIDDevice
        let connection: CapsLockInputState
        switch BuiltInKeyboard.openKey() {
        case let .success((device, source)):
            keyboard = device
            connection = source == .builtIn ? .active : .karabiner
        case .failure(let issue):
            state = BuiltInKeyboard.permitted ? .unavailable(issue) : .permissionRequired
            return
        }
        device = keyboard
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceSetInputValueMatching(keyboard, BuiltInKeyboard.Element.key.matching)
        IOHIDDeviceRegisterInputValueCallback(keyboard, { context, result, _, value in
            guard let context, result == kIOReturnSuccess else { return }
            Unmanaged<BuiltInCapsLockInput>.fromOpaque(context).takeUnretainedValue().receive(value)
        }, context)
        IOHIDDeviceRegisterRemovalCallback(keyboard, { context, _, _ in
            guard let context else { return }
            Unmanaged<BuiltInCapsLockInput>.fromOpaque(context).takeUnretainedValue().state = .unavailable(.disconnected)
        }, context)
        started = mach_absolute_time()
        state = connection
        IOHIDDeviceScheduleWithRunLoop(keyboard, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func receive(_ value: IOHIDValue) {
        let timestamp = IOHIDValueGetTimeStamp(value)
        guard state.listensForPress, timestamp == 0 || timestamp >= started else { return }
        let element = IOHIDValueGetElement(value)
        guard press.receive(page: IOHIDElementGetUsagePage(element), usage: IOHIDElementGetUsage(element),
                            value: IOHIDValueGetIntegerValue(value)) else { return }
        // Leave IOKit before changing the power state or closing a device.
        DispatchQueue.main.async { [weak self, started] in
            guard let self, self.state.listensForPress, self.started == started else { return }
            self.onPress?()
        }
    }

    func stop() {
        state = .inactive
        if let device {
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceRegisterInputValueCallback(device, nil, nil)
            IOHIDDeviceRegisterRemovalCallback(device, nil, nil)
            IOHIDDeviceClose(device, 0)
        }
        device = nil
        press = CapsLockPress()
    }

    deinit { stop() }
}
