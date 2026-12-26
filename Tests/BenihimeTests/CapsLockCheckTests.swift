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

    @Test func languageSwitchDoesNotHideShortPressInstructionsOrCountAsAKey() {
        let check = CapsLockCheck(input: .permissionRequired, hints: .init())
        check.signal(.sourceChanged)
        #expect(check.signals == [.sourceChanged])
        #expect(check.advice.contains("テキスト入力"))
        #expect(check.advice.contains("オフ"))
        #expect(check.advice.contains("入力監視"))
        #expect(check.advice.contains("benihime"))
        #expect(!check.advice.contains("届きました"))
    }

    @Test(arguments: [CapsLockInputState.permissionRequired, .active, .unavailable(.occupied), .inactive])
    func setupShowsWhereToFindTheInstalledAppAndReportsPermissionChanges(input: CapsLockInputState) throws {
        let app = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/benihime.app")
        let setup = ShortPressSetup(input: input, app: app, request: { Issue.record("Unexpected permission request") },
                                    recheck: { Issue.record("Unexpected recheck") }, close: {})
        #expect(setup.status.contains("準備ができました") == (input == .active))
        #expect(setup.status.contains("許可を待っています") == (input == .permissionRequired))
        let host = NSHostingView(rootView: setup.background(Color(nsColor: .windowBackgroundColor)))
        let size = host.fittingSize
        #expect(size.width == 470 && size.height >= 130 && size.height < 530)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        #expect(rep.pixelsWide > 0 && rep.pixelsHigh > 0)
    }

    @Test(arguments: [CapsLockInputState.active, .permissionRequired, .unavailable(.missing)])
    func diagnosticFitsTheSamePanelBeforeAndAfterAPress(input: CapsLockInputState) throws {
        let check = CapsLockCheck(input: input, hints: .init())
        let buttons = check.makeAlert().buttons.map(\.title)
        #expect(buttons.prefix(2) == ["閉じる", "キーボード設定を開く…"])
        #expect(buttons.contains("短押しを有効にする…") == (input == .permissionRequired))
        #expect(buttons.contains("短押しの接続を確認…") == (input.issue != nil))
        let view = CapsLockCheckView(check: check)
        let before = try #require(ImageRenderer(content: view).nsImage)
        let hosted = NSHostingView(rootView: view).fittingSize
        if input == .active {
            check.signal(.physical)
            check.signal(.modifier)
            check.signal(.latch)
        }
        check.signal(.sourceChanged)
        let after = try #require(ImageRenderer(content: view).nsImage)
        #expect(hosted.width == 340 && hosted.height > 140)
        #expect(before.size.width == 340 && before.size.height > 140)
        #expect(before.size == after.size)
    }
}
