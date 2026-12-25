import Foundation
import IOKit.ps
import Testing
@testable import BenihimeCore

struct EnergyPolicyTests {
    private func charge(_ percent: Int, ac: Bool = false) -> BatteryState? {
        BatteryState(current: percent, maximum: 100, onBattery: !ac)
    }

    @Test func defaultsAndDisabledMaster() {
        var config = AutoOffSettings()
        #expect(config.enabled && config.isValid)
        #expect(config.heat == .fair && config.warmSeconds == 60 && config.batteryPercent == 20)
        config.enabled = false
        var policy = EnergyPolicy(settings: config)
        for heat in [HeatLevel.fair, .serious, .critical, .nominal] {
            #expect(policy.evaluate(heat: heat, battery: charge(1), closed: true, now: 900) == nil)
        }
        #expect(!policy.watchingWarmInterval)
    }

    @Test(arguments: AutoOffSettings.durations)
    func selectedDurationRequiresContinuousClosedLid(_ seconds: Int) {
        var config = AutoOffSettings()
        config.warmSeconds = seconds
        var policy = EnergyPolicy(settings: config)
        #expect(policy.evaluate(heat: .fair, battery: nil, closed: false, now: 0) == nil)
        let start = policy.evaluate(heat: .fair, battery: nil, closed: true, now: 1)
        if seconds == 0 {
            #expect(start == .sustainedHeat)
            return
        }
        #expect(start == nil && policy.watchingWarmInterval)
        #expect(policy.evaluate(heat: .fair, battery: nil, closed: true, now: Double(seconds)) == nil)
        #expect(policy.evaluate(heat: .fair, battery: nil, closed: true, now: Double(seconds + 1)) == .sustainedHeat)
    }

    @Test func openingCoolingAndUnknownLidResetWarmTimer() {
        var policy = EnergyPolicy()
        let interruptions: [(HeatLevel, Bool?)] = [(.nominal, true), (.fair, nil), (.fair, false)]
        for (index, sample) in interruptions.enumerated() {
            let t = Double(index * 60)
            #expect(policy.evaluate(heat: .fair, battery: nil, closed: true, now: t) == nil)
            #expect(policy.evaluate(heat: sample.0, battery: nil, closed: sample.1, now: t + 59) == nil)
            #expect(!policy.watchingWarmInterval)
        }
        #expect(policy.evaluate(heat: .serious, battery: nil, closed: false, now: 180) == .highHeat)
    }

    @Test func thermalChoicesAndBatteryOnlyMode() {
        for threshold in AutoOffSettings.heatLevels {
            var config = AutoOffSettings()
            config.heat = threshold
            config.batteryPercent = nil
            var policy = EnergyPolicy(settings: config)
            #expect(policy.evaluate(heat: .nominal, battery: charge(1), closed: true, now: 0) == nil)
            #expect(policy.evaluate(heat: .fair, battery: charge(1), closed: false, now: 500) == nil)
            let hot = policy.evaluate(heat: .serious, battery: charge(1), closed: false, now: 501)
            #expect(hot == (threshold == .critical ? nil : .highHeat))
            #expect(policy.evaluate(heat: .critical, battery: nil, closed: nil, now: 502) == .highHeat)
        }
        var onlyBattery = AutoOffSettings()
        onlyBattery.heat = nil
        var policy = EnergyPolicy(settings: onlyBattery)
        #expect(policy.evaluate(heat: .critical, battery: charge(25), closed: true, now: 0) == nil)
        #expect(policy.evaluate(heat: .critical, battery: charge(20), closed: true, now: 1) == .lowBattery)
    }

    @Test(arguments: AutoOffSettings.batteryLevels)
    func batteryThresholdOnlyWhileDischarging(_ percent: Int) {
        var config = AutoOffSettings()
        config.batteryPercent = percent
        var policy = EnergyPolicy(settings: config)
        #expect(policy.evaluate(heat: .nominal, battery: nil, closed: true, now: 0) == nil)
        #expect(policy.evaluate(heat: .nominal, battery: charge(1, ac: true), closed: true, now: 1) == nil)
        #expect(policy.evaluate(heat: .nominal, battery: charge(percent + 1), closed: true, now: 2) == nil)
        #expect(policy.evaluate(heat: .nominal, battery: charge(percent), closed: false, now: 3) == .lowBattery)
        #expect(policy.evaluate(heat: .nominal, battery: charge(percent - 1), closed: true, now: 4) == .lowBattery)
    }

    @Test func usesOnlyInternalBatteryAndNormalizesCapacity() {
        var sample: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
            kIOPSCurrentCapacityKey: 1320, kIOPSMaxCapacityKey: 6000
        ]
        #expect(BatteryState.parse(sample) == charge(22))
        sample[kIOPSPowerSourceStateKey] = kIOPSACPowerValue
        #expect(BatteryState.parse(sample) == charge(22, ac: true))
        sample[kIOPSTypeKey] = "UPS"
        #expect(BatteryState.parse(sample) == nil)
        #expect(BatteryState.parse([:]) == nil)
        #expect(BatteryState(current: 2, maximum: 0, onBattery: true) == nil)
        #expect(charge(101) == nil && charge(-1) == nil)
    }

    @Test func settingsAndStopReasonSurviveRelaunchUntilExplicitRearm() throws {
        let name = "benihime-energy-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = Preferences(defaults)
        var config = prefs.autoOff
        config.warmSeconds = 120
        config.batteryPercent = nil
        prefs.autoOff = config
        prefs.stop(for: .highHeat)
        let restarted = Preferences(try #require(UserDefaults(suiteName: name)))
        #expect(restarted.autoOff == config && !restarted.awake && restarted.stopReason == .highHeat)
        config.enabled = false
        restarted.autoOff = config
        #expect(!restarted.awake && prefs.autoOff == config)
        restarted.awake = true
        #expect(prefs.stopReason == nil && prefs.awake)
        prefs.stop(for: .transport)
        #expect(!restarted.awake && restarted.stopReason == .transport)
    }

    @Test func malformedOrEmptyRulesCannotSilentlyDisableProtection() throws {
        let name = "benihime-energy-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = Preferences(defaults)
        var config = AutoOffSettings()
        config.heat = nil
        config.batteryPercent = nil
        #expect(!config.isValid)
        prefs.autoOff = config
        #expect(prefs.autoOff == AutoOffSettings())
        config.enabled = false
        #expect(config.isValid)
        prefs.autoOff = config
        #expect(prefs.autoOff == config)
        config.warmSeconds = -1
        #expect(!config.isValid)
        defaults.set(try JSONEncoder().encode(config), forKey: "AutoOff")
        #expect(prefs.autoOff == AutoOffSettings())
        defaults.set(Data([0xff]), forKey: "AutoOff")
        #expect(prefs.autoOff == AutoOffSettings())
    }

    @Test func waitsForPowerCleanupNeverSleepsAfterReopenOrAnUnverifiedOff() {
        let automatic = SleepRequest(manual: false, now: 0)
        #expect(automatic.action(power: .checking, display: .off, panel: .normal, closed: true, now: 0) == .wait)
        #expect(automatic.action(power: .off, display: .off, panel: .normal, closed: false, now: 1) == .cancel)
        #expect(automatic.action(power: .off, display: .off, panel: .normal, closed: nil, now: 1) == .cancel)
        #expect(automatic.action(power: .off, display: .off, panel: .normal, closed: true, now: 2) == .request)
        #expect(automatic.action(power: .off, display: .off, panel: .normal, closed: true, now: 15) == .blocked)
        for power in [PowerState.on, .external, .unknown, .failed(enabling: false)] {
            #expect(automatic.action(power: power, display: .off, panel: .normal, closed: true, now: 3) == .blocked)
        }
        let manual = SleepRequest(manual: true, now: 0)
        #expect(manual.action(power: .off, display: .off, panel: .switching, closed: false, now: 1) == .wait)
        #expect(manual.action(power: .off, display: .off, panel: .restoreFailed, closed: false, now: 1) == .blocked)
        #expect(manual.action(power: .off, display: .releaseFailed, panel: .normal, closed: false, now: 2) == .blocked)
        #expect(manual.action(power: .off, display: .off, panel: .normal, closed: false, now: 3) == .request)
    }

    @Test func idlePollingIsBoundedAndTestModeKeepsItsResolution() {
        func seconds(_ on: Bool, observed: Bool = true, testing: Bool = false, retry: Bool = false) -> Double? {
            Monitoring.interval(enabled: on, observingLid: observed, testing: testing,
                                transitioning: false, risk: false, retry: retry)
        }
        #expect(seconds(false) == nil)
        #expect(seconds(true) == 5 && seconds(true, observed: false) == 2)
        #expect(seconds(false, retry: true) == 5 && seconds(true, testing: true) == 1)
        var lastCheck = 0.0
        var lastAudit = 0.0
        var launches = 0
        for t in stride(from: 5.0, through: 3600, by: 5) {
            switch Monitoring.check(power: .on, testing: false, sinceCheck: t - lastCheck, sinceAudit: t - lastAudit) {
            case .none: break
            case .registry: lastCheck = t
            case .full: launches += 1; lastCheck = t; lastAudit = t
            }
        }
        #expect(launches == 20)
        #expect(Monitoring.check(power: .on, testing: true, sinceCheck: 2, sinceAudit: 5) == .registry)
        #expect(Monitoring.check(power: .failed(enabling: false), testing: false, sinceCheck: 5, sinceAudit: 5) == .full)
    }
}
