import AppKit
import BenihimeCore
import Testing
@testable import benihime

// Construct the real menu off-screen. Do not register a status item or run
// applicationDidFinishLaunching, which starts the power and display sessions.
@MainActor
struct MenuBarTests {
    @Test(arguments: [true, false])
    func statusAndActions(enabled: Bool) throws {
        let name = "benihime.tests.menu." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults)
        preferences.awake = enabled
        preferences.virtualDisplay = enabled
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
        let display = try action("仮想画面を維持し、閉じたら内蔵画面を消す", "toggleDisplay")
        #expect(display.state == (enabled ? .on : .off))
        let autoOff = try action("自動 OFF の設定…　" + (enabled ? "有効" : "無効"), "showSettings")
        #expect(autoOff.keyEquivalent == ",")
        _ = try action("持ち運び前にスリープ…", "prepareForTravel")
        _ = try action("使い方と復旧手順", "showGuide")
        let quit = try action("スリープを戻して終了", "quit")
        #expect(quit.keyEquivalent == "q")
        let lidTest = try #require(menu.item(withTitle: "蓋を閉じるテストを開始…"))
        #expect(!lidTest.isEnabled)
    }
}
