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
        check.signal(.press)
        #expect(check.advice.contains("届きました"))
        check.signal(.sourceChanged)
        #expect(check.advice.contains("入力ソース"))
        let remap = CapsLockCheck(input: .active, hints: .init(remapped: true))
        #expect(remap.advice.contains("修飾キー"))
    }

    @Test func karabinerReportsConnectionAndPressSeparately() {
        let check = CapsLockCheck(input: .karabiner, hints: .init(karabinerKeyboard: true))
        #expect(check.pressLabel == "Karabiner の Caps Lock")
        #expect(check.advice.contains("Karabiner との連携…"))
        check.signal(.modifier)
        check.signal(.latch)
        #expect(!check.signals.contains(.press) && !check.advice.contains("届きました"))
        check.signal(.press)
        #expect(check.advice.contains("Karabiner 経由で押下が届きました"))
        check.signal(.sourceChanged)
        #expect(check.advice.contains("テキスト入力"))
        let unavailable = CapsLockCheck(input: .unavailable(.karabinerUnavailable), hints: .init())
        #expect(unavailable.advice.contains("Karabiner との連携…"))
        #expect(!unavailable.advice.contains("一時停止"))
        let busy = CapsLockCheck(input: .unavailable(.occupied), hints: .init(karabinerKeyboard: true))
        #expect(busy.advice.contains("短押しの接続を確認…"))
        #expect(busy.advice.contains("短押し用ルール"))
        busy.signal(.sourceChanged)
        #expect(busy.advice.contains("テキスト入力"))
        #expect(!busy.advice.contains("短押し用ルール"))
    }

    @Test func optionalKarabinerRuleOnlyExtendsBuiltInCapsLock() throws {
        let json = try JSONSerialization.jsonObject(with: Data(KarabinerCapsLockRule.json.utf8))
        let rule = try #require(json as? [String: Any])
        #expect(Set(rule.keys) == ["description", "manipulators"])
        let entries = try #require(rule["manipulators"] as? [[String: Any]])
        try #require(entries.count == 1)
        let entry = entries[0]
        #expect(Set(entry.keys) == ["type", "from", "to", "conditions"])
        #expect(entry["type"] as? String == "basic")
        let condition: NSDictionary = ["type": "device_if", "identifiers": [["is_built_in_keyboard": true]]]
        let from: NSDictionary = ["key_code": "caps_lock", "modifiers": ["optional": ["any"]]]
        let to: [NSDictionary] = [["key_code": "caps_lock", "hold_down_milliseconds": 200], ["key_code": "vk_none"]]
        #expect(entry["conditions"] as? [NSDictionary] == [condition])
        #expect(entry["from"] as? NSDictionary == from)
        #expect(entry["to"] as? [NSDictionary] == to)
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

    @Test(arguments: [CapsLockInputState.permissionRequired, .active, .karabiner,
                      .unavailable(.occupied), .unavailable(.karabinerUnavailable), .inactive])
    func setupShowsWhereToFindTheInstalledAppAndReportsPermissionChanges(input: CapsLockInputState) throws {
        let app = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/benihime.app")
        let setup = ShortPressSetup(input: input, app: app, request: { Issue.record("Unexpected permission request") },
                                    recheck: { Issue.record("Unexpected recheck") }, close: {})
        #expect(setup.status.contains("準備ができました") == (input == .active))
        #expect(setup.status.contains("Karabiner 経由") == (input == .karabiner))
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

    @Test(arguments: [CapsLockInputState.active, .karabiner, .permissionRequired, .unavailable(.missing),
                      .unavailable(.karabinerUnavailable), .unavailable(.occupied)])
    func diagnosticFitsTheSamePanelBeforeAndAfterAPress(input: CapsLockInputState) throws {
        let check = CapsLockCheck(input: input, hints: .init())
        let buttons = check.makeAlert().buttons.map(\.title)
        #expect(buttons.prefix(2) == ["閉じる", "キーボード設定を開く…"])
        #expect(buttons.contains("短押しを有効にする…") == (input == .permissionRequired))
        let karabiner = input == .karabiner || input.issue == .karabinerUnavailable
        #expect(buttons.contains("Karabiner との連携…") == karabiner)
        #expect(buttons.contains("短押しの接続を確認…") == (input.issue != nil && !karabiner))
        let view = CapsLockCheckView(check: check)
        let before = try #require(ImageRenderer(content: view).nsImage)
        let hosted = NSHostingView(rootView: view).fittingSize
        if input.listensForPress {
            check.signal(.press)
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
