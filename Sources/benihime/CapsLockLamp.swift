import Foundation
import IOKit
import IOKit.hid

protocol CapsLockLamp: AnyObject {
    func setLight(_ on: Bool) -> Bool
    func close()
}

/// Open only a built-in keyboard with the requested element. Separate
/// non-exclusive connections keep input usable even if LED writes fail.
enum BuiltInKeyboard {
    static var permitted: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    static func open(matching match: CFDictionary, output: Bool) -> (IOHIDDevice, IOHIDElement)? {
        guard permitted else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOHIDDeviceKey),
                                           &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { return nil }
            defer { IOObjectRelease(service) }
            guard let keyboard = IOHIDDeviceCreate(kCFAllocatorDefault, service),
                  IOHIDDeviceConformsTo(keyboard, 0x01, 0x06),
                  (IOHIDDeviceGetProperty(keyboard, kIOHIDBuiltInKey as CFString) as? NSNumber)?.boolValue == true,
                  let elements = IOHIDDeviceCopyMatchingElements(keyboard, match, 0) as? [IOHIDElement],
                  let element = elements.first(where: {
                      let type = IOHIDElementGetType($0)
                      return output ? type == kIOHIDElementTypeOutput :
                          (type == kIOHIDElementTypeInput_Button || type == kIOHIDElementTypeInput_ScanCodes ||
                           type == kIOHIDElementTypeInput_Misc)
                  }),
                  IOHIDDeviceOpen(keyboard, 0) == kIOReturnSuccess else { continue }
            return (keyboard, element)
        }
    }
}

/// Prefer the built-in keyboard's LED output independently of the logical lock.
final class BuiltInCapsLockLamp: CapsLockLamp {
    private var device: IOHIDDevice?
    private var output: IOHIDElement?

    private func connect() -> Bool {
        if device != nil { return true }
        let led = [kIOHIDElementUsagePageKey: 0x08, kIOHIDElementUsageKey: 0x02] as CFDictionary
        guard let (keyboard, element) = BuiltInKeyboard.open(matching: led, output: true) else { return false }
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
