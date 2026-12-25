import Foundation
import IOKit
import IOKit.hid

protocol CapsLockLamp: AnyObject {
    func setLight(_ on: Bool) -> Bool
    func close()
}

/// Prefer the built-in keyboard's Caps Lock LED output independently of
/// the logical lock. No HID input callbacks, exclusive grabs or remapping.
final class BuiltInCapsLockLamp: CapsLockLamp {
    private var device: IOHIDDevice?
    private var output: IOHIDElement?

    private func connect() -> Bool {
        if device != nil { return true }
        // Don't request any extra permissions to use the LED directly.
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else {
            return false
        }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOHIDDeviceKey),
                                           &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { return false }
            defer { IOObjectRelease(service) }
            guard let keyboard = IOHIDDeviceCreate(kCFAllocatorDefault, service),
                  IOHIDDeviceConformsTo(keyboard, 0x01, 0x06),
                  (IOHIDDeviceGetProperty(keyboard, kIOHIDBuiltInKey as CFString) as? NSNumber)?.boolValue == true,
                  let elements = IOHIDDeviceCopyMatchingElements(keyboard, [
                      kIOHIDElementUsagePageKey: 0x08,
                      kIOHIDElementUsageKey: 0x02
                  ] as CFDictionary, 0) as? [IOHIDElement],
                  let led = elements.first(where: { IOHIDElementGetType($0) == kIOHIDElementTypeOutput }),
                  IOHIDDeviceOpen(keyboard, 0) == kIOReturnSuccess else { continue }
            device = keyboard
            output = led
            return true
        }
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
