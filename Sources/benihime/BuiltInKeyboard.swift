import Foundation
import IOKit
import IOKit.hid

/// The public diagnosis describes the stage that failed, never a device ID.
enum KeyboardIssue: Error, CaseIterable {
    case discovery, missing, element, occupied, denied, connection, disconnected

    static func opening(_ result: IOReturn) -> Self {
        switch result {
        case kIOReturnExclusiveAccess, kIOReturnBusy: return .occupied
        case kIOReturnNotPermitted, kIOReturnNotPrivileged: return .denied
        default: return .connection
        }
    }

    var description: String {
        switch self {
        case .discovery: return "機器一覧を取得できません"
        case .missing: return "内蔵キーボード未検出"
        case .element: return "Caps Lock 未検出"
        case .occupied: return "キーボードが使用中"
        case .denied: return "接続が拒否されました"
        case .connection: return "キーボード接続失敗"
        case .disconnected: return "キーボード接続切れ"
        }
    }

    var advice: String {
        switch self {
        case .occupied:
            return "キーボードが使用中です。キー割り当てを変えるアプリがあれば一時停止し、「状態を再確認」を押します。"
        case .denied:
            return "macOS が内蔵キーへの接続を拒否しました。入力監視で benihime がオンか確認し、紅姫を開き直してください。"
        case .element:
            return "内蔵キーボードに接続できましたが、Caps Lock の入力を見つけられませんでした。修飾キーの割り当てを確認してください。"
        case .discovery, .missing, .connection, .disconnected:
            return "蓋を開けたまま「状態を再確認」を押します。短押しが使えるまでは、長押しまたは「紅」から切り替えられます。"
        }
    }
}

/// Open only the built-in keyboard. Input and LED access stay independent.
enum BuiltInKeyboard {
    enum Element {
        case key, lamp

        var matching: CFDictionary {
            let page: UInt32 = self == .key ? CapsLockPress.page : 0x08
            let usage: UInt32 = self == .key ? CapsLockPress.usage : 0x02
            return [kIOHIDElementUsagePageKey: page, kIOHIDElementUsageKey: usage] as CFDictionary
        }

        func accepts(_ type: IOHIDElementType) -> Bool {
            switch self {
            case .lamp: return type == kIOHIDElementTypeOutput
            case .key: return type == kIOHIDElementTypeInput_Button || type == kIOHIDElementTypeInput_ScanCodes ||
                type == kIOHIDElementTypeInput_Misc
            }
        }
    }

    static var permitted: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    // The keyboard and trackpad can share the same Apple product name.
    // Prefer the advertised keyboard usage, including composite devices.
    // Some drivers expose their element collections only after open.
    static func declaresKeyboard(_ pairs: Any?) -> Bool {
        guard let pairs = pairs as? [[String: NSNumber]] else { return false }
        return pairs.contains {
            $0[kIOHIDDeviceUsagePageKey]?.uint32Value == 0x01 &&
                $0[kIOHIDDeviceUsageKey]?.uint32Value == 0x06
        }
    }

    // On some Apple keyboards Built-In is published on the keyboard's
    // event driver, not the HID device itself. Never search parent buses.
    static func isInternal(virtual: Bool, device: Bool?, driver: @autoclosure () -> Bool?,
                           transport: String?, vendor: Int?, product: String?) -> Bool {
        guard !virtual, transport != "Virtual", transport?.hasPrefix("Bluetooth") != true else { return false }
        if let builtIn = device ?? driver() { return builtIn }
        // A product name alone must never select an external keyboard.
        return transport == kIOHIDTransportSPIValue && vendor == 0x05ac &&
            (product == "Apple Internal Keyboard / Trackpad" || product == "Apple Internal Keyboard")
    }

    private static func matches(_ keyboard: IOHIDDevice, service: io_service_t) -> Bool {
        func property(_ key: String) -> Any? {
            IOHIDDeviceGetProperty(keyboard, key as CFString)
        }
        guard declaresKeyboard(property(kIOHIDDeviceUsagePairsKey)) ||
                IOHIDDeviceConformsTo(keyboard, 0x01, 0x06) else { return false }
        func driverBuiltIn() -> Bool? {
            let flag = IORegistryEntrySearchCFProperty(
                service, kIOServicePlane, kIOHIDBuiltInKey as CFString, kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively)
            )
            return (flag as? NSNumber)?.boolValue
        }
        return isInternal(
            virtual: (property(kIOHIDVirtualHIDevice) as? NSNumber)?.boolValue == true ||
                IOObjectConformsTo(service, "IOHIDUserDevice") != 0,
            device: (property(kIOHIDBuiltInKey) as? NSNumber)?.boolValue, driver: driverBuiltIn(),
            transport: property(kIOHIDTransportKey) as? String,
            vendor: (property(kIOHIDVendorIDKey) as? NSNumber)?.intValue,
            product: property(kIOHIDProductKey) as? String
        )
    }

    static func open(_ target: Element) -> Result<(IOHIDDevice, IOHIDElement), KeyboardIssue> {
        guard permitted else { return .failure(.denied) }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOHIDDeviceKey),
                                           &iterator) == KERN_SUCCESS else { return .failure(.discovery) }
        defer { IOObjectRelease(iterator) }
        var issue = KeyboardIssue.missing
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { return .failure(issue) }
            defer { IOObjectRelease(service) }
            guard let keyboard = IOHIDDeviceCreate(kCFAllocatorDefault, service),
                  matches(keyboard, service: service) else { continue }
            let result = IOHIDDeviceOpen(keyboard, 0)
            guard result == kIOReturnSuccess else {
                issue = .opening(result)
                continue
            }
            guard let elements = IOHIDDeviceCopyMatchingElements(keyboard, target.matching, 0) as? [IOHIDElement],
                  let element = elements.first(where: { target.accepts(IOHIDElementGetType($0)) }) else {
                IOHIDDeviceClose(keyboard, 0)
                issue = .element
                continue
            }
            return .success((keyboard, element))
        }
    }
}
