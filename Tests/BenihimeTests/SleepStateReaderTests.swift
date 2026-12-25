import Testing
@testable import BenihimeCore

struct SleepStateReaderTests {
    @Test func initialStateUsesRegistryOnlyForMissingRow() {
        let empty = "System-wide power settings:\nCurrently in use:\n sleep 2"
        #expect(SleepStateReader.parse(empty, ifMissing: { false }) == false)
        #expect(SleepStateReader.parse(empty, ifMissing: { true }) == true)
        #expect(SleepStateReader.parse(empty, ifMissing: { nil }) == nil)
        #expect(SleepStateReader.parse("SleepDisabled 2", ifMissing: { false }) == nil)
        #expect(SleepStateReader.parse("SleepDisabled 1", ifMissing: { false }) == true)
    }

    @Test func parsesOnlyExplicitGlobalSleepValues() {
        #expect(SleepStateReader.parse("System-wide power settings:\n SleepDisabled\t\t1\n") == true)
        #expect(SleepStateReader.parse("  SleepDisabled  0\n sleep 0 (sleep prevented by something)") == false)
        #expect(SleepStateReader.parse("sleep 0") == nil)
        #expect(SleepStateReader.parse("SleepDisabled 2") == nil)
        #expect(SleepStateReader.parse("SleepDisabled 0 1") == nil)
        #expect(SleepStateReader.parse("SleepDisabled 1\nSleepDisabled 0") == nil)
    }
}
