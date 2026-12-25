import Foundation

public enum StopReason: String, Sendable {
    case transport, highHeat, sustainedHeat, lowBattery

    public var description: String {
        switch self {
        case .transport: return "持ち運びのため OFF"
        case .highHeat: return "高温のため自動 OFF"
        case .sustainedHeat: return "蓋を閉じた状態で熱が上がり自動 OFF"
        case .lowBattery: return "バッテリー残量が少ないため自動 OFF"
        }
    }
}

public struct BatteryState: Equatable, Sendable {
    public let percent: Int
    public let onBattery: Bool

    public init?(current: Int, maximum: Int, onBattery: Bool) {
        guard maximum > 0, (0...maximum).contains(current) else { return nil }
        percent = Int((100 * Double(current) / Double(maximum)).rounded(.down))
        self.onBattery = onBattery
    }

    public var description: String { "\(onBattery ? "バッテリー" : "外部電源") \(percent)%" }
}

public enum HeatLevel: String, Codable, Sendable {
    case nominal, fair, serious, critical

    public init(_ value: ProcessInfo.ThermalState) {
        switch value {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .serious
        }
    }

    public var description: String {
        switch self {
        case .nominal: return "通常"
        case .fair: return "やや高い"
        case .serious: return "高い"
        case .critical: return "非常に高い"
        }
    }
}

/// nil disables just that rule. Saving an invalid threshold must never
/// silently disable the other rule or interpret a corrupt number as 100%.
public struct AutoOffSettings: Codable, Equatable, Sendable {
    public static let durations = [0, 30, 60, 120, 300]
    public static let batteryLevels = [5, 10, 15, 20, 25, 30, 40, 50]
    public static let heatLevels: [HeatLevel] = [.fair, .serious, .critical]

    public var enabled = true
    public var heat: HeatLevel? = .fair
    public var warmSeconds = 60
    public var batteryPercent: Int? = 20

    public init() {}

    public var isValid: Bool {
        (!enabled || heat != nil || batteryPercent != nil) &&
            Self.durations.contains(warmSeconds) &&
            (heat.map(Self.heatLevels.contains) ?? true) &&
            (batteryPercent.map(Self.batteryLevels.contains) ?? true)
    }

    public var summary: String {
        guard enabled else { return "無効" }
        var rules = [String]()
        if let heat {
            if heat == .fair {
                let delay = warmSeconds == 0 ? "すぐ" : "\(warmSeconds) 秒"
                rules.append("閉じて「やや高い」で \(delay) · 「高い」以上ですぐ")
            } else {
                rules.append("熱状態「\(heat.description)」以上")
            }
        }
        if let batteryPercent { rules.append("残量 \(batteryPercent)% 以下") }
        return rules.joined(separator: " / ")
    }
}

/// Durations use uptime. An interruption in a continuous fair interval
/// resets the clock. Only user-selected conditions can stop a session.
public struct EnergyPolicy {
    private var warmSince: TimeInterval?
    public private(set) var settings: AutoOffSettings

    public init(settings: AutoOffSettings = AutoOffSettings()) {
        self.settings = settings
    }

    public mutating func evaluate(
        heat: HeatLevel, battery: BatteryState?, closed: Bool?, now: TimeInterval
    ) -> StopReason? {
        guard settings.enabled else { return nil }
        if let threshold = settings.heat,
           heat == .critical || (heat == .serious && threshold != .critical) {
            return .highHeat
        }
        if let floor = settings.batteryPercent, let battery,
           battery.onBattery && battery.percent <= floor { return .lowBattery }
        guard settings.heat == .fair, heat == .fair, closed == true else {
            warmSince = nil
            return nil
        }
        let start = warmSince ?? now
        warmSince = start
        return now - start >= TimeInterval(settings.warmSeconds) ? .sustainedHeat : nil
    }

    public var watchingWarmInterval: Bool { warmSince != nil }
}

/// A request lasts only through the current deactivation. Never put an
/// already re-opened computer back to sleep after a late helper reply.
public struct SleepRequest {
    public enum Action: Equatable { case wait, cancel, request, blocked }
    public let manual: Bool
    private let start: TimeInterval
    public init(manual: Bool, now: TimeInterval) {
        self.manual = manual
        start = now
    }

    public func action(
        power: PowerState, display: DisplayState, panel: PanelState, closed: Bool?, now: TimeInterval
    ) -> Action {
        if !manual && closed != true { return .cancel }
        if now - start >= 15 { return .blocked }
        if power == .checking || panel == .switching { return .wait }
        guard power == .off, display == .off else { return .blocked }
        // With a closed lid the OS may have taken its panel offline,
        // delaying a pending brightness restore until the next wake.
        if manual && panel != .normal { return .blocked }
        return .request
    }
}

/// Timers back up IOKit notifications. Steady operation reads the power
/// registry directly. Changes and periodic audits still go through pmset.
public enum Monitoring {
    public enum Check { case none, registry, full }

    public static func interval(
        enabled: Bool, observingLid: Bool,
        testing: Bool, transitioning: Bool, risk: Bool, retry: Bool
    ) -> TimeInterval? {
        if testing || transitioning { return 1 }
        if risk { return 2 }
        if retry { return 5 }
        guard enabled else { return nil }
        return observingLid ? 5 : 2
    }

    public static func check(
        power: PowerState, testing: Bool, sinceCheck: TimeInterval, sinceAudit: TimeInterval
    ) -> Check {
        if power == .checking { return .none }
        if power.needsAttention { return sinceCheck >= 5 ? .full : .none }
        if power == .off { return .none }
        if sinceAudit >= 180 { return .full }
        if sinceCheck >= (testing ? 2 : 30) { return .registry }
        return .none
    }
}
