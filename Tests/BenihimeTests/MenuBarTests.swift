import AppKit
import BenihimeCore
import Testing
@testable import benihime

// Construct the real menu off-screen. Do not register a status item or run
// applicationDidFinishLaunching, which starts the power and display sessions.
@MainActor
struct MenuBarTests {
    @Test func capsLockMenuExplainsTheAvailableInputMethod() throws {
        let name = "benihime.tests.menu." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = Preferences(defaults)
        let filter = CapsLockTests.Filter()
        let input = CapsLockTests.Input()
        let link = CapsLockLink(device: CapsLockTests.Device(), filter: filter, input: input)
        let delegate = AppDelegate(preferences: prefs, capsLock: link)
        filter.permission = false
        link.apply(.linked(on: false, acceptingKey: true))
        let menu = delegate.makeMenu(for: nil)
        let warning = try #require(menu.items.first { $0.title.hasPrefix("警告の原因と対処…") })
        #expect(warning.isEnabled && warning.target === delegate)
        #expect(warning.action == NSSelectorFromString("showWarnings"))
        #expect(delegate.responds(to: warning.action))
        #expect(warning.title.contains("Caps Lock"))
        #expect(warning.toolTip?.contains("アクセシビリティ") == true)
        #expect(menu.item(withTitle: "状態を再確認")?.isEnabled == true)
        let permission = try #require(menu.item(withTitle: CapsLockWarning.accessibility.rawValue))
        #expect(hasAction(permission, selector: "openAccessibility", target: delegate))
        #expect(menu.item(withTitle: "アクセシビリティ設定を開く…")?.isEnabled == true)
        #expect(menu.item(withTitle: "短押しを有効にする…") == nil)
        filter.permission = true
        input.result = .permissionRequired
        #expect(link.poll() == nil)
        delegate.menuNeedsUpdate(menu)
        #expect(menu.item(withTitle: "アクセシビリティ設定を開く…") == nil)
        #expect(!menu.items.contains { $0.title.hasPrefix("警告の原因と対処…") })
        let hold = try #require(menu.item(withTitle: "Caps Lock　長押しのみ · 入力監視が未許可"))
        #expect(hasAction(hold, selector: "checkCapsLockInput", target: delegate))
        let enable = try #require(menu.item(withTitle: "短押しを有効にする…"))
        #expect(enable.isEnabled && enable.action == NSSelectorFromString("enableShortPress"))
        #expect(delegate.responds(to: enable.action))
        let check = try #require(menu.item(withTitle: "Caps Lock の動作確認…"))
        #expect(check.isEnabled && check.action == NSSelectorFromString("checkCapsLockInput"))
        #expect(delegate.responds(to: check.action))
        input.result = .unavailable(.missing)
        delegate.menuNeedsUpdate(menu)
        #expect(menu.item(withTitle: "Caps Lock　長押しのみ · 内蔵キーボード未検出")?.isEnabled == true)
        #expect(menu.item(withTitle: "短押しを有効にする…") == nil)
        #expect(menu.item(withTitle: "短押しの接続を確認…")?.isEnabled == true)
        input.result = .unavailable(.karabinerUnavailable)
        delegate.menuNeedsUpdate(menu)
        #expect(menu.item(withTitle: "Caps Lock　長押しのみ · Karabiner 接続失敗")?.isEnabled == true)
        #expect(menu.item(withTitle: "Karabiner との連携…")?.isEnabled == true)
        input.result = .karabiner
        delegate.menuNeedsUpdate(menu)
        let via = try #require(menu.item(withTitle: "Caps Lock　Karabiner 経由"))
        #expect(hasAction(via, selector: "checkCapsLockInput", target: delegate))
        let setup = try #require(menu.item(withTitle: "Karabiner との連携…"))
        #expect(hasAction(setup, selector: "enableShortPress", target: delegate))
        #expect(!menu.items.contains { $0.title.contains("長押しのみ") || $0.title.contains("警告の原因") })
        input.result = .active
        delegate.menuNeedsUpdate(menu)
        let short = try #require(menu.item(withTitle: "Caps Lock　短押しで切替"))
        #expect(hasAction(short, selector: "checkCapsLockInput", target: delegate))
        #expect(menu.item(withTitle: "Karabiner との連携…") == nil)
        #expect(menu.item(withTitle: "短押しを有効にする…") == nil)
        #expect(menu.item(withTitle: "Caps Lock の動作確認…")?.isEnabled == true)
    }

    private func hasAction(_ item: NSMenuItem, selector: String, target: AppDelegate) -> Bool {
        item.isEnabled && item.action == NSSelectorFromString(selector) && item.target === target &&
            target.responds(to: item.action)
    }

    @Test(arguments: [true, false])
    func statusAndActions(enabled: Bool) throws {
        let name = "benihime.tests.menu." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults)
        preferences.awake = enabled
        preferences.virtualDisplay = enabled
        preferences.capsLockLinked = enabled
        var settings = AutoOffSettings()
        settings.enabled = enabled
        preferences.autoOff = settings
        let delegate = AppDelegate(preferences: preferences)
        let button = NSButton()
        let menu = delegate.makeMenu(for: button)
        #expect(button.title == "紅")
        #expect(button.imagePosition == .imageLeading)
        #expect(menu.delegate === delegate)
        #expect(!menu.autoenablesItems)
        #expect(menu.items.first?.title.hasPrefix("benihime") == true)
        let count = menu.numberOfItems
        menu.update()
        #expect(menu.numberOfItems == count)

        func action(_ title: String, _ selector: String) throws -> NSMenuItem {
            let item = try #require(menu.item(withTitle: title))
            #expect(item.isEnabled)
            #expect(item.action == NSSelectorFromString(selector))
            #expect(item.target === delegate)
            #expect(delegate.responds(to: item.action))
            return item
        }
        _ = try action(enabled ? "スリープ防止を OFF にする" : "スリープ防止を ON にする", "togglePower")
        let key = try action("Caps Lock を紅姫専用にする", "toggleCapsLockLink")
        #expect(key.state == (enabled ? .on : .off))
        let display = try action("仮想画面を維持し、閉じたら内蔵画面を消す", "toggleDisplay")
        #expect(display.state == (enabled ? .on : .off))
        let autoOff = try action("自動 OFF の設定…　" + (enabled ? "有効" : "無効"), "showSettings")
        #expect(autoOff.keyEquivalent == ",")
        _ = try action("持ち運び前にスリープ…", "prepareForTravel")
        _ = try action("使い方と復旧手順", "showGuide")
        _ = try action("アップデートを確認…", "checkForUpdates")
        #expect(menu.item(withTitle: "アップデートの接続設定…") == nil)
        let cleanup = try action("旧版の更新用トークンを削除…", "forgetLegacyToken")
        #expect(cleanup.isAlternate && cleanup.keyEquivalentModifierMask == .option)
        let update = try action("更新ファイルを開く…", "selectUpdate")
        #expect(update.isAlternate && update.keyEquivalentModifierMask == .option)
        let quit = try action("スリープを戻して終了", "quit")
        #expect(quit.keyEquivalent == "q")
        let lidTest = try #require(menu.item(withTitle: "蓋を閉じるテストを開始…"))
        #expect(!lidTest.isEnabled)
    }
}
