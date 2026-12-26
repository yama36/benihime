import Foundation
import Testing
@testable import BenihimeCore

struct PowerSessionTests {
    private final class Fake {
        let name = "benihime-test-\(UUID().uuidString)"
        lazy var defaults = UserDefaults(suiteName: name)!
        var setting: Bool? = false
        var accepted = true
        var apply = true
        var writes: [Bool] = []
        var recordWasDurable = false

        func session() -> PowerSession {
            PowerSession(preferences: defaults, read: { self.setting }) { enabled in
                self.recordWasDurable = self.defaults.bool(forKey: PowerSession.ownershipKey)
                self.writes.append(enabled)
                if self.apply { self.setting = enabled }
                return self.accepted
            }
        }
        deinit { defaults.removePersistentDomain(forName: name) }
    }

    @Test func firstUseStartsOffWithTheDedicatedKeyAndVirtualDisplayAvailable() {
        let fake = Fake()
        let preferences = Preferences(fake.defaults)
        #expect(!preferences.awake && preferences.virtualDisplay && preferences.capsLockLinked)
        preferences.beginSession()
        #expect(fake.defaults.persistentDomain(forName: fake.name)?["Awake"] as? Bool == false)
        #expect(fake.session().reconcile(enabled: preferences.awake) == .off)
        #expect(fake.writes.isEmpty)
    }

    @Test func onlyLaunchingResetsTheRequestAndRestoresAnOwnedPowerChange() {
        let fake = Fake()
        let preferences = Preferences(fake.defaults)
        preferences.awake = true
        preferences.virtualDisplay = false
        preferences.capsLockLinked = false
        var config = preferences.autoOff
        config.enabled = false
        config.batteryPercent = 30
        preferences.autoOff = config
        #expect(fake.session().reconcile(enabled: preferences.awake) == .on)
        let next = Preferences(fake.defaults)
        #expect(next.awake)
        next.beginSession()
        #expect(!next.awake && !next.virtualDisplay && !next.capsLockLinked)
        #expect(next.autoOff == config)
        #expect(fake.defaults.bool(forKey: PowerSession.ownershipKey))
        #expect(fake.session().reconcile(enabled: next.awake) == .off)
        #expect(fake.writes == [true, false])
        #expect(!fake.defaults.bool(forKey: PowerSession.ownershipKey))
    }

    @Test func startingOffKeepsAutoStopHistoryAndLeavesExternalPowerSettingsAlone() {
        let fake = Fake()
        let preferences = Preferences(fake.defaults)
        preferences.stop(for: .highHeat)
        fake.setting = true
        preferences.beginSession()
        #expect(preferences.stopReason == .highHeat && !preferences.awake)
        #expect(fake.session().reconcile(enabled: preferences.awake) == .external)
        #expect(fake.writes.isEmpty)
    }

    @Test func verifiesBothDirectionsAndAvoidsRepeatedWrites() {
        let fake = Fake()
        let session = fake.session()
        #expect(session.reconcile(enabled: true) == .on)
        #expect(fake.recordWasDurable)
        #expect(session.reconcile(enabled: true) == .on)
        #expect(session.reconcile(enabled: false) == .off)
        #expect(session.reconcile(enabled: false) == .off)
        #expect(fake.writes == [true, false])
        #expect(!fake.defaults.bool(forKey: PowerSession.ownershipKey))
    }

    @Test func leavesExternalAndInitiallyUnverifiableSettingsAlone() {
        let fake = Fake()
        let session = fake.session()
        fake.setting = true
        #expect(session.reconcile(enabled: true) == .external)
        #expect(session.reconcile(enabled: false) == .external)
        fake.setting = nil
        #expect(session.reconcile(enabled: true) == .unknown)
        #expect(session.reconcile(enabled: false) == .unknown)
        #expect(fake.writes.isEmpty)
    }

    @Test func doesNotTrustExitStatusAlone() {
        let fake = Fake()
        fake.apply = false
        let session = fake.session()
        #expect(session.reconcile(enabled: true) == .failed(enabling: true))
        #expect(!fake.defaults.bool(forKey: PowerSession.ownershipKey))
        fake.apply = true
        fake.accepted = false
        #expect(session.reconcile(enabled: true) == .failed(enabling: true))
        fake.accepted = true
        #expect(session.reconcile(enabled: false) == .off)
    }

    @Test func restoresOwnedSettingAfterRestartAndFailedOff() {
        let fake = Fake()
        #expect(fake.session().reconcile(enabled: true) == .on)
        fake.apply = false
        #expect(fake.session().reconcile(enabled: false) == .failed(enabling: false))
        #expect(fake.defaults.bool(forKey: PowerSession.ownershipKey))
        fake.setting = nil
        fake.apply = true
        #expect(fake.session().reconcile(enabled: false) == .off)
        #expect(fake.writes == [true, false, false])
    }

    @Test func repairsDriftOnlyWhileEnabled() {
        let fake = Fake()
        let session = fake.session()
        #expect(session.reconcile(enabled: true) == .on)
        fake.setting = false
        #expect(session.reconcile(enabled: true) == .on)
        #expect(fake.writes == [true, true])
        #expect(session.reconcile(enabled: false) == .off)
        fake.setting = true
        #expect(session.reconcile(enabled: false) == .external)
    }
}
