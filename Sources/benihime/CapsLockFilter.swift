import ApplicationServices
import CoreGraphics
import Foundation

/// Adapted from Capsomnia's DedicatedCapsLockMode (MIT, see LICENSE).
/// Remove just Caps Lock. Shift, shortcuts, text, and other modifiers pass
/// through untouched. Only flagsChanged events need their key code checked.
enum CapsLockFilterPolicy {
    static func flags(_ flags: CGEventFlags) -> CGEventFlags {
        flags.subtracting(.maskAlphaShift)
    }

    static func consumes(_ type: CGEventType, key: @autoclosure () -> Int64) -> Bool {
        type == .flagsChanged && key() == 57
    }
}

enum CapsFilterState: Equatable {
    case inactive, active, permissionRequired, unavailable

    var warning: String? {
        switch self {
        case .permissionRequired: return "専用キーにはアクセシビリティの許可が必要です"
        case .unavailable: return "Caps Lock の専用キー設定を確認できません"
        default: return nil
        }
    }
}

protocol CapsLockFiltering: AnyObject {
    var state: CapsFilterState { get }
    var isActive: Bool { get }
    var onChange: ((_ capsLockEvent: Bool) -> Void)? { get set }
    func start(prompt: Bool)
    func stop()
}

/// Attached only to the current user's session, on the main run loop.
/// A callback never reads text or schedules an operation for a letter key.
final class CapsLockFilter: CapsLockFiltering {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private(set) var state: CapsFilterState = .inactive
    var onChange: ((_ capsLockEvent: Bool) -> Void)?
    var isActive: Bool {
        guard let tap, state == .active else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func start(prompt: Bool) {
        let trusted = prompt ? AXIsProcessTrustedWithOptions([
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
        ] as CFDictionary) : AXIsProcessTrusted()
        guard trusted else {
            stop()
            state = .permissionRequired
            return
        }
        if isActive { return }
        stop()
        let types: [CGEventType] = [.flagsChanged, .keyDown, .keyUp]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let filter = Unmanaged<CapsLockFilter>.fromOpaque(context).takeUnretainedValue()
                return filter.handle(type, event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            state = .unavailable
            return
        }
        guard let runLoopSource = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            state = .unavailable
            return
        }
        tap = port
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        state = CGEvent.tapIsEnabled(tap: port) ? .active : .unavailable
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, type == .tapDisabledByTimeout {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            if !isActive { state = .unavailable }
            notify(capsLockEvent: false)
            return Unmanaged.passUnretained(event)
        }
        guard state == .active else { return Unmanaged.passUnretained(event) }
        if CapsLockFilterPolicy.consumes(type, key: event.getIntegerValueField(.keyboardEventKeycode)) {
            notify(capsLockEvent: true)
            return nil
        }
        if event.flags.contains(.maskAlphaShift) {
            event.flags = CapsLockFilterPolicy.flags(event.flags)
        }
        return Unmanaged.passUnretained(event)
    }

    private func notify(capsLockEvent: Bool) {
        // Return control to WindowServer before reading HID or updating UI.
        DispatchQueue.main.async { [weak self] in self?.onChange?(capsLockEvent) }
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        state = .inactive
    }

    deinit { stop() }
}
