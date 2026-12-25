import IOKit.pwr_mgt
import Testing
@testable import BenihimeCore

struct DisplayAwakeAssertionTests {
    @Test func createsAndReleasesOnlyOnce() {
        var released: [IOPMAssertionID] = []
        var created = 0
        let assertion = DisplayAwakeAssertion(
            create: { id in created += 1; id.pointee = 7; return kIOReturnSuccess },
            release: { id in released.append(id); return kIOReturnSuccess }
        )
        #expect(assertion.setActive(true))
        #expect(assertion.setActive(true))
        #expect(assertion.isActive)
        #expect(assertion.setActive(false))
        #expect(assertion.setActive(false))
        #expect(!assertion.isActive)
        #expect(created == 1)
        #expect(released == [7])
    }

    @Test func transientFailureKeepsAssertionForRetry() {
        var results: [IOReturn] = [kIOReturnInternalError, kIOReturnSuccess]
        var released: [IOPMAssertionID] = []
        let assertion = DisplayAwakeAssertion(
            create: { id in id.pointee = 7; return kIOReturnSuccess },
            release: { id in released.append(id); return results.removeFirst() }
        )
        #expect(assertion.setActive(true))
        #expect(!assertion.setActive(false))
        #expect(assertion.isActive)
        #expect(assertion.setActive(false))
        #expect(!assertion.isActive)
        #expect(released == [7, 7])
    }

    @Test func staleIDsAreDropped() {
        for error in [kIOReturnBadArgument, kIOReturnNotPermitted] {
            let assertion = DisplayAwakeAssertion(
                create: { id in id.pointee = 7; return kIOReturnSuccess }, release: { _ in error }
            )
            #expect(assertion.setActive(true))
            #expect(assertion.setActive(false))
            #expect(!assertion.isActive)
        }
    }
}
