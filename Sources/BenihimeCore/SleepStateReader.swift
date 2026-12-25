import Foundation

public enum SleepStateReader {
    public static func registryConfirmsAwake() -> Bool {
        PowerRegistry.boolean("SleepDisabled") == true
    }

    public static func isDisabled() -> Bool? {
        let result = CommandRunner.run("/usr/bin/pmset", ["-g"], timeout: 3)
        guard result.status == 0 else { return nil }
        // On a Mac where disablesleep has never been set, pmset can omit
        // this row. Only trust an explicit value in the live I/O Registry.
        return parse(result.stdout) { PowerRegistry.boolean("SleepDisabled") }
    }

    static func parse(_ output: String, ifMissing: () -> Bool? = { nil }) -> Bool? {
        let rows = output.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace) }
            .filter { $0.first?.lowercased() == "sleepdisabled" }
        if rows.isEmpty { return ifMissing() }
        guard rows.count == 1, rows[0].count == 2 else { return nil }
        switch rows[0][1] {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    public static func hasInternalBattery() -> Bool {
        let result = CommandRunner.run("/usr/bin/pmset", ["-g", "batt"], timeout: 3)
        return result.status == 0 && result.stdout.contains("InternalBattery")
    }
}
