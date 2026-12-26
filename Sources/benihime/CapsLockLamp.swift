import Foundation
import IOKit
import IOKit.hid

protocol CapsLockLamp: AnyObject {
    func setLight(_ on: Bool) -> Bool
    func close()
}

/// Prefer the built-in keyboard's LED output independently of the logical lock.
final class BuiltInCapsLockLamp: CapsLockLamp {
    private var device: IOHIDDevice?
    private var output: IOHIDElement?

    private func connect() -> Bool {
        if device != nil { return true }
        guard case let .success((keyboard, element)) = BuiltInKeyboard.open(.lamp) else { return false }
        device = keyboard
        output = element
        return true
    }

    func setLight(_ on: Bool) -> Bool {
        guard connect(), let device, let output else { return false }
        let value = IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, output, mach_absolute_time(), on ? 1 : 0)
        guard IOHIDDeviceSetValue(device, output, value) == kIOReturnSuccess else {
            close()
            return false
        }
        return true
    }

    func close() {
        if let device { IOHIDDeviceClose(device, 0) }
        device = nil
        output = nil
    }

    deinit { close() }
}
