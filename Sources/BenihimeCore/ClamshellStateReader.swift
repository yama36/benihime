import Foundation
import IOKit

public enum ClamshellStateReader {
    public static func isClosed() -> Bool? {
        PowerRegistry.boolean("AppleClamshellState")
    }
}

enum PowerRegistry {
    static func boolean(_ key: String) -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        guard let value = IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }

        if let boolValue = value as? Bool {
            return boolValue
        }

        guard let number = value as? NSNumber, number == 0 || number == 1 else { return nil }
        return number.boolValue
    }
}
