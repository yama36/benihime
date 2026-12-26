import Carbon.HIToolbox
import IOKit.hid
import SwiftUI

enum CapsLockSignal: Hashable {
    case press, modifier, latch, sourceChanged
}

enum KeyboardSettingsPane: String, CaseIterable {
    case accessibility = "com.apple.preference.security?Privacy_Accessibility"
    case inputMonitoring = "com.apple.preference.security?Privacy_ListenEvent"
    case keyboard = "com.apple.Keyboard-Settings.extension"

    var path: String {
        switch self {
        case .accessibility: return "「プライバシーとセキュリティ」→「アクセシビリティ」"
        case .inputMonitoring: return "「プライバシーとセキュリティ」→「入力監視」"
        case .keyboard: return "「キーボード」"
        }
    }

    func open(using openPage: (URL) -> Bool, onFailure: (String) -> Void) {
        guard let page = URL(string: "x-apple.systempreferences:" + rawValue), openPage(page) else {
            onFailure("アップルメニューから「システム設定」→\(path) を開いてください。")
            return
        }
    }

    @MainActor func open() {
        open(using: NSWorkspace.shared.open) { message in
            let alert = NSAlert()
            alert.messageText = "設定画面を開けませんでした"
            alert.informativeText = message
            NSApp.activate()
            alert.runModal()
        }
    }
}

/// Read the current HID configuration only while the user asks for help.
/// Keep two hints, never device IDs, application lists or whole mappings.
struct CapsLockHints {
    var remapped = false
    var karabinerKeyboard = false

    static func movesCapsLock(_ value: Any?) -> Bool {
        let capsLock = UInt64(CapsLockPress.page) << 32 | UInt64(CapsLockPress.usage)
        guard let pairs = value as? [[String: Any]] else { return false }
        return pairs.contains { pair in
            guard let from = pair[kIOHIDKeyboardModifierMappingSrcKey] as? NSNumber,
                  let to = pair[kIOHIDKeyboardModifierMappingDstKey] as? NSNumber else { return false }
            return from.uint64Value == capsLock && to.uint64Value != capsLock
        }
    }

    static func current() -> Self {
        var result = Self()
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return result }
        for service in services where IOHIDServiceClientConformsTo(service, 1, 6) != 0 {
            func property(_ key: String) -> Any? {
                IOHIDServiceClientCopyProperty(service, key as CFString)
            }
            if BuiltInKeyboard.isKarabiner(
                driver: false, manufacturer: property(kIOHIDManufacturerKey) as? String,
                vendor: (property(kIOHIDVendorIDKey) as? NSNumber)?.intValue,
                product: property(kIOHIDProductKey) as? String
            ) {
                result.karabinerKeyboard = true
            }
            guard (property(kIOHIDBuiltInKey) as? NSNumber)?.boolValue == true else { continue }
            if movesCapsLock(property(kIOHIDUserKeyUsageMapKey)) ||
                movesCapsLock(property(kIOHIDKeyboardModifierMappingPairsKey)) {
                result.remapped = true
            }
        }
        return result
    }
}

@MainActor
final class CapsLockCheck: ObservableObject {
    let input: CapsLockInputState
    let hints: CapsLockHints
    @Published private(set) var signals: Set<CapsLockSignal> = []

    init(input: CapsLockInputState, hints: CapsLockHints) {
        self.input = input
        self.hints = hints
    }

    func signal(_ signal: CapsLockSignal) {
        if !signals.contains(signal) { signals.insert(signal) }
    }

    var pressLabel: String { input == .karabiner ? "Karabiner の Caps Lock" : "内蔵キーの押下" }

    var advice: String {
        if input.issue == .karabinerUnavailable || (input.issue == .occupied && hints.karabinerKeyboard),
           let title = input.setupTitle {
            let next = signals.contains(.sourceChanged) ? keyAdvice :
                "長押しだけ効く場合は、同じ画面から短押し用ルールをコピーできます。"
            return "Karabiner を起動したまま「\(title)」で「状態を再確認」を押してください。\n" + next
        }
        if input.issue != nil {
            let hint = signals.contains(.sourceChanged) || hints.remapped || hints.karabinerKeyboard
                ? "\n" + keyAdvice : ""
            return "入力監視は許可済みです。「短押しの接続を確認…」で再試行できます。" + hint
        }
        guard input == .permissionRequired else { return keyAdvice }
        let access = "短押しには「入力監視」で benihime をオンにします。許可しない場合は 1 秒ほど押してください。"
        return keyAdvice.isEmpty ? access : keyAdvice + "\n" + access
    }

    private var keyAdvice: String {
        if signals.contains(.sourceChanged) {
            // Changing sources can also come from the menu or an app switch.
            // It is a hint, never a physical Caps Lock press.
            return "Caps Lock で入力ソースが変わる場合は「キーボード」→「テキスト入力」→「編集」で「Caps Lock キーで〜と切り替える」をオフにします。"
        }
        if input == .karabiner {
            if signals.contains(.press) {
                return "Karabiner 経由で押下が届きました。この画面を閉じて、もう一度押すと切り替わります。"
            }
            return "Karabiner は起動したままで使えます。短押しが届かない場合は「Karabiner との連携…」を開いてください。"
        }
        if hints.remapped {
            return "内蔵キーボードの Caps Lock に別の動作が割り当てられています。「キーボードショートカット」→「修飾キー」とキー変更アプリを確認してください。"
        }
        if signals.contains(.press) {
            return "内蔵キーの押下が紅姫に届きました。この画面を閉じて、もう一度押すと切り替わります。"
        }
        if hints.karabinerKeyboard {
            return "Karabiner は起動したままで使えます。Caps Lock にほかのキーが割り当てられていないか確認してください。"
        }
        if signals.contains(.latch) && input != .active {
            return "大文字固定の変化を確認しました。この画面を閉じて、同じ長さで押すと切り替わります。"
        }
        if input == .permissionRequired { return "" }
        return "反応がなければ「キーボードショートカット」→「修飾キー」の Caps Lock と、キー変更アプリでの割り当てを確認してください。"
    }

    func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Caps Lock の動作確認"
        alert.informativeText = "内蔵キーを短く押し、反応がなければ 1 秒間押してください。ON／OFF を試すにはこの画面を閉じてください。"
        alert.addButton(withTitle: "閉じる")
        alert.addButton(withTitle: "キーボード設定を開く…")
        if let title = input.setupTitle { alert.addButton(withTitle: title) }
        let view = NSHostingView(rootView: CapsLockCheckView(check: self))
        view.setFrameSize(view.fittingSize)
        alert.accessoryView = view
        return alert
    }

    func run(link: CapsLockLink, enableShortPress: () -> Void) {
        let alert = makeAlert()
        let center = DistributedNotificationCenter.default()
        let observer = center.addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.signal(.sourceChanged) }
        }
        link.onTestSignal = { [weak self] in self?.signal($0) }
        NSApp.activate()
        let result = alert.runModal()
        center.removeObserver(observer)
        link.onTestSignal = nil
        if result == .alertSecondButtonReturn { KeyboardSettingsPane.keyboard.open() }
        if result == .alertThirdButtonReturn { enableShortPress() }
    }
}

struct CapsLockCheckView: View {
    @ObservedObject var check: CapsLockCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 8) {
                row(check.pressLabel, detected: check.signals.contains(.press),
                    waiting: check.input.listensForPress ? "待機中" :
                        (check.input == .permissionRequired ? "入力監視が未許可" : check.input.issue?.description ?? "停止中"))
                Divider()
                row("macOS の Caps Lock 通知", detected: check.signals.contains(.modifier))
                row("大文字固定の変化", detected: check.signals.contains(.latch))
                row("入力ソースの切り替え", detected: check.signals.contains(.sourceChanged), isHint: true)
            }
            .padding(12)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            Text(check.advice)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: check.input.listensForPress ? 78 : 108, alignment: .topLeading)
        }
        .frame(width: 340, alignment: .leading)
    }

    private func row(_ label: String, detected: Bool, waiting: String = "未検出", isHint: Bool = false) -> some View {
        HStack {
            Text(label)
            Spacer()
            if detected && isHint {
                Label("切り替わりました", systemImage: "arrow.left.arrow.right").foregroundStyle(.orange)
            } else if detected {
                Label("検出", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Text(waiting).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 19)
    }
}
