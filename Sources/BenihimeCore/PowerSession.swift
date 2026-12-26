import Foundation

public enum PowerState: Equatable, Sendable {
    case checking, on, off, unknown, external, failed(enabling: Bool)

    public var needsAttention: Bool {
        switch self {
        case .unknown, .external, .failed: return true
        default: return false
        }
    }

    public var description: String {
        switch self {
        case .checking: return "スリープ設定を確認中…"
        case .on: return "スリープ防止　ON"
        case .off: return "スリープ防止　OFF"
        case .unknown: return "スリープ設定を読み取れません"
        case .external: return "ほかの設定でスリープが無効です"
        case .failed(true): return "ON を確認できません · 再試行します"
        case .failed(false): return "OFF を確認できません · 復旧が必要です"
        }
    }
}

/// Access only from the power queue. SleepDisabled is global and survives
/// abnormal termination. Record our intent before invoking sudo, so a restart
/// can finish an interrupted OFF without claiming another tool's setting.
public final class PowerSession {
    static let ownershipKey = "ManagedSleepDisabled"
    static let helper = "/Library/PrivilegedHelperTools/benihime-pmset"
    private let preferences: UserDefaults
    private let read: () -> Bool?
    private let write: (Bool) -> Bool

    public convenience init() {
        self.init(preferences: .standard, read: SleepStateReader.isDisabled) { enabled in
            guard FileManager.default.isExecutableFile(atPath: PowerSession.helper) else { return false }
            let result = CommandRunner.run(
                "/usr/bin/sudo", ["-n", "--", PowerSession.helper, enabled ? "on" : "off"], timeout: 4
            )
            return result.status == 0
        }
    }

    init(preferences: UserDefaults, read: @escaping () -> Bool?, write: @escaping (Bool) -> Bool) {
        self.preferences = preferences
        self.read = read
        self.write = write
    }

    private var ownsChange: Bool {
        get { preferences.bool(forKey: Self.ownershipKey) }
        set {
            guard ownsChange != newValue else { return }
            preferences.set(newValue, forKey: Self.ownershipKey)
            preferences.synchronize()
        }
    }

    public func reconcile(enabled: Bool) -> PowerState {
        let before = read()
        if before == true && !ownsChange { return .external }
        if before == enabled {
            if !enabled { ownsChange = false }
            return enabled ? .on : .off
        }
        // Do not create a new global override if the initial state is unknown.
        // An outstanding OFF still needs to be attempted in this situation.
        if before == nil && (enabled || !ownsChange) { return .unknown }

        if enabled { ownsChange = true }
        let accepted = write(enabled)
        let after = read()
        if after == false { ownsChange = false }
        guard accepted, after == enabled else { return .failed(enabling: enabled) }
        return enabled ? .on : .off
    }
}

public struct Preferences {
    private let defaults: UserDefaults
    public init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["Awake": false, "VirtualDisplay": true, "CapsLockLinked": true])
    }

    /// Only a new GUI process starts a session. A diagnostic read or a wake
    /// must not cancel the current request. Keep stop and recovery records.
    public func beginSession() {
        defaults.set(false, forKey: "Awake")
        defaults.synchronize()
    }

    public var awake: Bool {
        get { defaults.bool(forKey: "Awake") }
        nonmutating set {
            defaults.set(newValue, forKey: "Awake")
            defaults.removeObject(forKey: "StopReason")
            defaults.synchronize()
        }
    }

    public var virtualDisplay: Bool {
        get { defaults.bool(forKey: "VirtualDisplay") }
        nonmutating set { defaults.set(newValue, forKey: "VirtualDisplay") }
    }

    public var capsLockLinked: Bool {
        get { defaults.bool(forKey: "CapsLockLinked") }
        nonmutating set {
            defaults.set(newValue, forKey: "CapsLockLinked")
            defaults.synchronize()
        }
    }

    public var autoOff: AutoOffSettings {
        get {
            guard let data = defaults.data(forKey: "AutoOff"),
                  let settings = try? JSONDecoder().decode(AutoOffSettings.self, from: data),
                  settings.isValid else { return AutoOffSettings() }
            return settings
        }
        nonmutating set {
            guard newValue.isValid, let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: "AutoOff")
            defaults.synchronize()
        }
    }

    public var stopReason: StopReason? {
        defaults.string(forKey: "StopReason").flatMap(StopReason.init(rawValue:))
    }

    public func stop(for reason: StopReason) {
        defaults.set(false, forKey: "Awake")
        defaults.set(reason.rawValue, forKey: "StopReason")
        defaults.synchronize()
    }
}
