import SwiftUI

/// Keep the installed app within reach while System Settings is in front.
/// The OS decides whether to list it and only the user can grant access.
struct ShortPressSetup: View {
    let input: CapsLockInputState
    let app: URL
    let request: () -> Void
    let recheck: () -> Void
    let close: () -> Void
    @State private var checkedAt: Date?
    @State private var copied = false

    private var ready: Bool { input == .active }

    var status: String {
        switch input {
        case .active: return "短押しの準備ができました"
        case .permissionRequired: return "入力監視の許可を待っています"
        case .unavailable(let issue): return issue.description
        case .inactive: return "専用キーは停止中です"
        }
    }

    private var instruction: String {
        switch input {
        case .active:
            return "この画面を閉じて Caps Lock を一度押し、ランプと「紅」の ON／OFF を確認してください。"
        case .permissionRequired:
            return "「プライバシーとセキュリティ」→「入力監視」で benihime をオンにします。紅姫は内蔵の Caps Lock だけを検知し、入力した文字を記録・送信しません。"
        case .unavailable(let issue):
            return "入力監視は許可されています。" + issue.advice
        case .inactive:
            return "蓋を開け、「紅」の専用キーのチェックと、アクセシビリティの許可を確認してください。"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(status, systemImage: ready ? "checkmark.circle.fill" : "keyboard")
                .font(.title2.bold()).foregroundStyle(ready ? Color.green : .primary)
            Text(instruction).fixedSize(horizontal: false, vertical: true)
            if input == .permissionRequired {
                Button("入力監視設定を開く", action: request)
                    .buttonStyle(.borderedProminent)
                VStack(alignment: .leading, spacing: 8) {
                    Text("一覧に benihime がないとき").font(.headline)
                    Text("「Finder で紅姫を表示」を押し、benihime を「入力監視」の一覧にドラッグします。「＋」から追加する場合は下のパスをコピーし、ファイル選択画面で ⇧⌘G → ⌘V → Return の順に押します。")
                        .fixedSize(horizontal: false, vertical: true)
                    Text((app.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 16) {
                        Button(copied ? "コピーしました" : "パスをコピー") {
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(app.path, forType: .string)
                        }
                        Button("Finder で紅姫を表示") {
                            NSWorkspace.shared.activateFileViewerSelecting([app])
                        }
                    }.buttonStyle(.link)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                Text("「終了して再度開く」が表示されたら選びます。入力言語も変わる場合は「テキスト入力」→「編集」で Caps Lock による切り替えをオフにします。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("キーボード設定を開く…") { KeyboardSettingsPane.keyboard.open() }.buttonStyle(.link)
            }
            Divider()
            HStack {
                if !ready {
                    Button("状態を再確認") {
                        checkedAt = Date()
                        recheck()
                    }
                    if let checkedAt {
                        Text(checkedAt.formatted(date: .omitted, time: .standard) + " に確認")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("閉じる", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 470, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
