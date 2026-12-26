import Foundation
import IOKit
import IOKit.hid

/// The public diagnosis describes the stage that failed, never a device ID.
enum KeyboardIssue: Error, CaseIterable {
    case discovery, missing, element, occupied, denied, connection, disconnected, karabinerUnavailable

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
        case .karabinerUnavailable: return "Karabiner 接続失敗"
        }
    }

    var advice: String {
        switch self {
        case .occupied:
            return "内蔵キーボードが使用中です。Karabiner をお使いの場合は起動したまま「状態を再確認」を押します。"
        case .karabinerUnavailable:
            return "Karabiner の仮想キーボードに接続できませんでした。Karabiner を起動したまま「状態を再確認」を押します。"
        case .denied:
            return "macOS がキーへの接続を拒否しました。入力監視で benihime がオンか確認し、紅姫を開き直してください。"
        case .element:
            return "内蔵キーボードに接続できましたが、Caps Lock の入力を見つけられませんでした。修飾キーの割り当てを確認してください。"
        case .discovery, .missing, .connection, .disconnected:
            return "蓋を開けたまま「状態を再確認」を押します。短押しが使えるまでは、長押しまたは「紅」から切り替えられます。"
        }
    }
}

/// Prefer the built-in keyboard. Only key input can use Karabiner's output.
enum BuiltInKeyboard {
    enum Source { case builtIn, karabiner }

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

    // Karabiner allows custom vendor IDs. Prefer the actual DriverKit class,
    // then its published manufacturer and product when macOS wraps the driver.
    static func isKarabiner(driver: Bool, manufacturer: String?, vendor: Int?, product: String?) -> Bool {
        if driver { return true }
        guard let product, manufacturer == "pqrs.org" || (manufacturer == nil && vendor == 0x16c0) else {
            return false
        }
        let name = "Karabiner DriverKit VirtualHIDKeyboard"
        return product == name || product.hasPrefix(name + " ")
    }

    private static func matches(_ keyboard: IOHIDDevice, service: io_service_t, source: Source) -> Bool {
        func property(_ key: String) -> Any? {
            IOHIDDeviceGetProperty(keyboard, key as CFString)
        }
        guard declaresKeyboard(property(kIOHIDDeviceUsagePairsKey)) ||
                IOHIDDeviceConformsTo(keyboard, 0x01, 0x06) else { return false }
        let vendor = (property(kIOHIDVendorIDKey) as? NSNumber)?.intValue
        let product = property(kIOHIDProductKey) as? String
        let karabiner = isKarabiner(
            driver: IOObjectConformsTo(service, "org_pqrs_Karabiner_DriverKit_VirtualHIDKeyboard") != 0,
            manufacturer: property(kIOHIDManufacturerKey) as? String, vendor: vendor, product: product
        )
        if source == .karabiner { return karabiner }
        guard !karabiner else { return false }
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
            vendor: vendor, product: product
        )
    }

    // Never subscribe to both, even briefly. Two down reports from a single
    // press could turn sleep prevention back on immediately after OFF.
    static func selectKey<Device>(_ open: (Source) -> Result<Device, KeyboardIssue>)
        -> Result<(Device, Source), KeyboardIssue> {
        switch open(.builtIn) {
        case .success(let device): return .success((device, .builtIn))
        case .failure(let issue):
            guard issue == .occupied || issue == .missing else { return .failure(issue) }
            switch open(.karabiner) {
            case .success(let device): return .success((device, .karabiner))
            case .failure(.missing): return .failure(issue)
            case .failure(.discovery): return .failure(.discovery)
            case .failure(.denied): return .failure(.denied)
            case .failure: return .failure(.karabinerUnavailable)
            }
        }
    }

    static func openKey() -> Result<(IOHIDDevice, Source), KeyboardIssue> {
        selectKey { source in open(.key, from: source).map { $0.0 } }
    }

    static func openLamp() -> Result<(IOHIDDevice, IOHIDElement), KeyboardIssue> {
        open(.lamp, from: .builtIn)
    }

    private static func open(_ target: Element, from source: Source) -> Result<(IOHIDDevice, IOHIDElement), KeyboardIssue> {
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
                  matches(keyboard, service: service, source: source) else { continue }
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
