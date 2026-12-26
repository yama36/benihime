import BenihimeCore

/// One source of truth for the status icon, menu and recovery window.
/// A past automatic stop or an optional short-press permission alone is not a fault.
struct StatusWarning: Equatable, Identifiable {
    enum Topic: String {
        case heat = "高温"
        case sleep = "スリープ要求"
        case power = "スリープ設定"
        case panel = "内蔵画面"
        case display = "仮想画面"
        case keyboard = "Caps Lock"
    }

    enum Action { case accessibility, revealApp, recovery }

    let id: Topic
    let title: String
    let instruction: String
    let action: Action?

    private init(_ topic: Topic, _ title: String, _ instruction: String, action: Action? = nil) {
        id = topic
        self.title = title
        self.instruction = instruction
        self.action = action
    }

    static func active(heat: HeatLevel, sleepFailed: Bool, power: PowerState, panel: PanelState,
                       display: DisplayState, keyboard: CapsLockWarning?) -> [Self] {
        var warnings = [Self]()
        if heat == .serious || heat == .critical {
            warnings.append(Self(.heat, "熱状態が「\(heat.description)」です",
                "スリープ防止が ON なら OFF にしてください。重い処理を止め、蓋を開けて通気のよい机の上で冷ましてください。カバンには入れないでください。"))
        }
        if sleepFailed {
            warnings.append(Self(.sleep, "スリープを要求できませんでした",
                "カバンに入れず、スリープ防止が OFF になったことを確認してください。作業を保存し、Apple メニューから「スリープ」を選び、実際にスリープしたことを確認してください。"))
        }
        if let warning = powerWarning(power) { warnings.append(warning) }
        if let warning = panelWarning(panel) { warnings.append(warning) }
        if let warning = displayWarning(display) { warnings.append(warning) }
        if let keyboard { warnings.append(keyboardWarning(keyboard)) }
        return warnings
    }

    private static func powerWarning(_ power: PowerState) -> Self? {
        switch power {
        case .checking, .on, .off: return nil
        case .unknown:
            return Self(.power, power.description,
                "蓋を開けたまま「状態を再確認」を押してください。状態がわかるまで閉じたままの作業や持ち運びは控えてください。", action: .recovery)
        case .external:
            return Self(.power, power.description,
                "ほかのスリープ制御アプリや設定を確認してください。そちらでスリープ防止を解除した後、「状態を再確認」を押します。紅姫はほかのアプリの設定を上書きしません。")
        case .failed(true):
            return Self(.power, "スリープ防止を ON にできません",
                "蓋を開けて「状態を再確認」を押します。改善しないときは、紅姫のインストーラをもう一度実行して電源設定用のヘルパーを修復してください。", action: .recovery)
        case .failed(false):
            return Self(.power, "スリープ防止を OFF にできません",
                "スリープ防止が残っている可能性があります。カバンに入れず、蓋を開けて「状態を再確認」を押します。改善しないときはガイドの「復旧・削除」を確認してください。", action: .recovery)
        }
    }

    private static func panelWarning(_ state: PanelState) -> Self? {
        switch state {
        case .normal, .systemOff, .disabled, .brightnessZero, .switching: return nil
        case .unverified:
            return Self(.panel, state.description,
                "内蔵画面が点灯したままの可能性があります。蓋を開けて「状態を再確認」を押し、机の上で蓋のテストをやり直してください。")
        case .restoreFailed:
            return Self(.panel, "内蔵画面を復旧できません",
                "蓋を開けたまま数秒待ち、キーボードで明るさを上げてください。暗いままなら「状態を再確認」を押し、ガイドの「復旧・削除」を確認してください。", action: .recovery)
        case .sensorUnknown:
            return Self(.panel, state.description,
                "蓋をしっかり開けて「状態を再確認」を押します。解消するまで蓋を開けたまま、メニューから操作してください。")
        }
    }

    private static func displayWarning(_ state: DisplayState) -> Self? {
        switch state {
        case .off, .preparing, .mirrored, .standalone: return nil
        case .sizeMismatch:
            return Self(.display, state.description,
                "表示サイズを保つため、ミラーリングを中止しました。蓋を開けて「状態を再確認」を押してください。解消するまでは画面を開けて操作してください。")
        case .extended, .mirrorFailed:
            return Self(.display, state == .extended ? "仮想画面が拡張表示になっています" : "ミラーリングできません",
                "外部モニターやほかの仮想画面を外し、フルスクリーンを解除して「状態を再確認」を押します。外部モニターを使い続ける場合は「仮想画面を維持し、閉じたら内蔵画面を消す」をオフにできます。")
        case .unsupported:
            return Self(.display, state.description,
                "この環境では仮想画面を作成できません。「仮想画面を維持し、閉じたら内蔵画面を消す」をオフにし、画面を操作するときは蓋を開けてください。")
        case .unavailable, .notDrawing, .assertionFailed:
            return Self(.display, state.description,
                "画面の自動操作を止めて蓋を開け、外部モニターやほかの仮想画面を外して「状態を再確認」を押します。解消するまで画面を閉じたままの操作は控えてください。")
        case .releaseFailed:
            return Self(.display, state.description,
                "「状態を再確認」を押します。改善しないときは作業を保存し、「スリープを戻して終了」を選びます。持ち運ぶ前に実際にスリープしたことを確認してください。")
        }
    }

    private static func keyboardWarning(_ reason: CapsLockWarning) -> Self {
        switch reason {
        case .accessibility:
            return Self(.keyboard, reason.rawValue,
                "許可が反映されるまで Caps Lock での切り替えは停止中です。「プライバシーとセキュリティ」→「アクセシビリティ」で benihime をオンにします。すでにオンなら一度オフにして戻し、一覧にない場合は「＋」で追加してください。", action: .accessibility)
        case .filter:
            return Self(.keyboard, reason.rawValue,
                "アクセシビリティで benihime の許可を確認し、キー割り当てを変更するアプリを一時停止して「状態を再確認」を押します。解消するまで「紅」から操作してください。", action: .accessibility)
        case .lamp, .unreadable, .mismatch:
            return Self(.keyboard, reason.rawValue,
                "ランプと実際の状態が違う可能性があります。「紅」の ON／OFF を確認し、キー割り当てを変更するアプリを一時停止して「状態を再確認」を押してください。")
        }
    }
}
