import IOKit.hid
import SwiftUI
import Testing
@testable import benihime

@MainActor
struct CapsLockCheckTests {
    @Test func highlightsOnlyMappingsAwayFromCapsLock() {
        let caps = UInt64(0x700000039)
        let control = UInt64(0x7000000E0)
        func pair(_ a: UInt64, _ b: UInt64) -> [String: NSNumber] {
            [kIOHIDKeyboardModifierMappingSrcKey: NSNumber(value: a),
             kIOHIDKeyboardModifierMappingDstKey: NSNumber(value: b)]
        }
        #expect(!CapsLockHints.movesCapsLock(nil))
        #expect(!CapsLockHints.movesCapsLock(["bad data"]))
        #expect(!CapsLockHints.movesCapsLock([pair(caps, caps), pair(control, caps)]))
        #expect(CapsLockHints.movesCapsLock([pair(control, caps), pair(caps, control)]))
        #expect(CapsLockHints.movesCapsLock([pair(caps, 0)]))
    }

    @Test func hintsNeverTreatAVirtualKeyboardAloneAsProofOfAConflict() {
        let check = CapsLockCheck(input: .active, hints: .init(karabinerKeyboard: true))
        #expect(check.advice.contains("Karabiner"))
        check.signal(.physical)
        #expect(check.advice.contains("届きました"))
        check.signal(.sourceChanged)
        #expect(check.advice.contains("入力ソース"))
        let remap = CapsLockCheck(input: .active, hints: .init(remapped: true))
        #expect(remap.advice.contains("修飾キー"))
    }

    @Test func diagnosticFitsTheSamePanelBeforeAndAfterAPress() throws {
        let check = CapsLockCheck(input: .active, hints: .init())
        let view = CapsLockCheckView(check: check)
        let before = try #require(ImageRenderer(content: view).nsImage)
        let hosted = NSHostingView(rootView: view).fittingSize
        check.signal(.physical)
        check.signal(.modifier)
        check.signal(.latch)
        let after = try #require(ImageRenderer(content: view).nsImage)
        #expect(hosted.width == 340 && hosted.height > 140)
        #expect(before.size.width == 340 && before.size.height > 140)
        #expect(before.size == after.size)
    }
}
