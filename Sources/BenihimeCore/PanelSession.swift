import CoreGraphics
import Foundation

public enum PanelState: String, Encodable {
    case normal, systemOff, disabled, brightnessZero, switching, unverified, restoreFailed, sensorUnknown

    public var needsAttention: Bool {
        self == .unverified || self == .restoreFailed || self == .sensorUnknown
    }

    public var description: String {
        switch self {
        case .normal: return "内蔵画面　通常"
        case .systemOff: return "内蔵画面　macOS が休止中"
        case .disabled: return "内蔵画面　無効"
        case .brightnessZero: return "内蔵画面　輝度 0"
        case .switching: return "内蔵画面を切り替え中…"
        case .unverified: return "内蔵画面の消灯を確認できません"
        case .restoreFailed: return "内蔵画面を復旧できません · 再試行中"
        case .sensorUnknown: return "蓋の状態を確認できません"
        }
    }
}

/// A single close/open cycle. Only brightness needs a durable undo record.
/// Display configuration is scoped to this process by Core Graphics.
final class PanelSession {
    private static let key = "SavedPanelBrightness"
    private let driver: PanelDriver
    private let defaults: UserDefaults
    private var disabledID: CGDirectDisplayID?
    private var attemptedDisable = false
    private var settleUntil: TimeInterval = 0
    private var retryEnableAt: TimeInterval = 0
    private var verifyReopen = false
    private(set) var state: PanelState = .normal

    init(driver: PanelDriver, defaults: UserDefaults) {
        self.driver = driver
        self.defaults = defaults
    }

    private var savedBrightness: Float? {
        (defaults.object(forKey: Self.key) as? NSNumber)?.floatValue
    }

    func isDisabling(_ id: CGDirectDisplayID, now: TimeInterval) -> Bool {
        disabledID == id && retryEnableAt == 0 && now < settleUntil
    }

    func close(keeping virtual: CGDirectDisplayID, now: TimeInterval) {
        verifyReopen = true
        let panel = driver.snapshot(virtual: virtual)
        switch panel {
        case .unknown:
            state = .unverified
        case .absent, .present(_, true, _):
            state = disabledID == nil ? .systemOff : .disabled
        case .present(let id, false, let canDisable):
            // Never cycle the display every second on systems that ignore
            // a successful transaction. Fall back to verified dimming.
            if !attemptedDisable && canDisable && savedBrightness == nil {
                attemptedDisable = true
                if driver.disable(id, keeping: virtual) {
                    disabledID = id
                    settleUntil = now + 2
                    state = .switching
                    return
                }
            }
            if isDisabling(id, now: now) {
                state = .switching
                return
            }
            state = darken(id, keeping: virtual) ? .brightnessZero : .unverified
        }
    }

    private func darken(_ id: CGDirectDisplayID, keeping virtual: CGDirectDisplayID) -> Bool {
        guard let current = driver.brightness(id), (0...1).contains(current) else { return false }
        if current == 0 { return true }
        if let saved = savedBrightness {
            guard saved > 0, saved <= 1 else { return false }
        } else {
            // Persist before writing zero, including across a sudden exit.
            defaults.set(current, forKey: Self.key)
            guard defaults.synchronize(), savedBrightness == current else {
                defaults.removeObject(forKey: Self.key)
                return false
            }
        }
        return driver.setBrightness(0, on: id, keeping: virtual) && driver.brightness(id) == 0
    }

    /// Called before giving up the virtual display, on an unknown lid
    /// reading, after a display failure, and on every open-lid retry.
    func restore(open: Bool, endCycle: Bool, now: TimeInterval) {
        if endCycle { attemptedDisable = false }
        guard disabledID != nil || savedBrightness != nil || (verifyReopen && open) else {
            state = .normal
            return
        }
        if let id = disabledID, now >= retryEnableAt {
            if driver.enable(id) && retryEnableAt == 0 { settleUntil = now + 2 }
            retryEnableAt = now + 2
        }
        guard case .present(let id, false, _) = driver.snapshot(virtual: nil) else {
            state = now < settleUntil ? .switching : .restoreFailed
            return
        }
        disabledID = nil
        retryEnableAt = 0
        if let original = savedBrightness {
            guard original > 0, original <= 1,
                  (driver.brightness(id) == original ||
                    driver.setBrightness(original, on: id, keeping: nil)),
                  let readback = driver.brightness(id), readback > 0,
                  abs(readback - original) <= 0.01 else {
                state = .restoreFailed
                return
            }
            defaults.removeObject(forKey: Self.key)
            defaults.synchronize()
        }
        verifyReopen = false
        state = .normal
    }
}
