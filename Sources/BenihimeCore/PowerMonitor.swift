import BenihimeDisplay
import Foundation
import IOKit
import IOKit.ps

extension BatteryState {
    /// Values are relative to each source's maximum, not necessarily mAh.
    /// Ignore UPSs and accessories; a charging adapter can still be at 20%.
    static func parse(_ info: [String: Any]) -> BatteryState? {
        guard info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let state = info[kIOPSPowerSourceStateKey] as? String,
              state == kIOPSACPowerValue || state == kIOPSBatteryPowerValue,
              let current = info[kIOPSCurrentCapacityKey] as? Int,
              let maximum = info[kIOPSMaxCapacityKey] as? Int else { return nil }
        return BatteryState(current: current, maximum: maximum, onBattery: state == kIOPSBatteryPowerValue)
    }

    public static func current() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            if let data = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
               let battery = parse(data) { return battery }
        }
        return nil
    }
}

/// Both run loop sources and their owner live on the main thread. Events
/// only signal a re-read; the registry remains the source of truth.
public final class PowerMonitor {
    private let onChange: () -> Void
    private var batterySource: CFRunLoopSource?
    private var port: IONotificationPortRef?
    private var lidObserver: io_object_t = 0
    public var observesLid: Bool { lidObserver != 0 }

    public init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ pointer in
            guard let pointer else { return }
            Unmanaged<PowerMonitor>.fromOpaque(pointer).takeUnretainedValue().onChange()
        }, context)?.takeRetainedValue() {
            batterySource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        guard let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() else { return }
        let status = IOServiceAddInterestNotification(port, service, kIOGeneralInterest, {
            pointer, _, message, _ in
            guard BHIsLidMessage(message), let pointer else { return }
            Unmanaged<PowerMonitor>.fromOpaque(pointer).takeUnretainedValue().onChange()
        }, context, &lidObserver)
        if status == KERN_SUCCESS {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    deinit {
        if let batterySource { CFRunLoopSourceInvalidate(batterySource) }
        if lidObserver != 0 { IOObjectRelease(lidObserver) }
        if let port { IONotificationPortDestroy(port) }
    }
}
