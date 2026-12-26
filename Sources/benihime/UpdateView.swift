import BenihimeCore
import SwiftUI

struct UpdateView: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        UpdateContent(screen: updater.screen, installed: updater.installedVersion) { action in
            switch action {
            case .close: updater.close()
            case .configure: updater.configure()
            case .check: updater.check()
            case .save(let token): updater.check(registering: token)
            case .forget: updater.forgetToken()
            case .install: updater.install()
            }
        }
    }
}

enum UpdateAction {
    case close, configure, check, save(UpdateToken), forget, install
}

struct UpdateContent: View {
    let screen: UpdateScreen
    let installed: String
    let action: (UpdateAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.pink)
                    .frame(width: 42, height: 42)
                    .background(.pink.opacity(0.11), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text("紅姫").font(.title2.bold())
                    Text("現在のバージョン　\(installed)").foregroundStyle(.secondary)
                }
                Spacer()
                Label("非公開", systemImage: "lock.fill").foregroundStyle(.secondary)
                    .font(.callout).help("GitHub  ·  yama36/benihime")
            }
            Divider()
            switch screen {
            case .working(let phase):
                progress(phase.rawValue)
            case .opening:
                progress("macOS のインストーラを開いています…", cancellable: false)
            case let .current(version, registered):
                message("更新はありません", icon: "checkmark.circle.fill", color: .green,
                        detail: (registered ? "接続を確認し、トークンをキーチェーンに保存しました。\n" : "") +
                        "確認したバージョンは \(version) です。")
                controls { closeButton }
            case let .ready(update):
                message("バージョン \(update.version) に更新できます", icon: "checkmark.shield.fill", color: .green,
                        detail: "更新ファイルの署名を確認しました。作業を保存し、蓋を開けたまま標準インストーラで管理者認証してください。更新時に仮想画面が一度止まります。設定は引き継がれます。")
                controls {
                    Button("あとで") { action(.close) }.keyboardShortcut(.cancelAction)
                    Button("アップデートする") { action(.install) }.keyboardShortcut(.defaultAction)
                }
            case let .connection(note, saved):
                UpdateConnectionView(note: note, saved: saved, action: action)
            case .failure(let reason):
                message("アップデートを完了できません", icon: "exclamationmark.triangle.fill", color: .orange,
                        detail: reason)
                controls {
                    Button("閉じる") { action(.close) }.keyboardShortcut(.cancelAction)
                    Button("再確認") { action(.check) }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 478, height: 356, alignment: .topLeading)
    }

    private var closeButton: some View {
        Button("閉じる") { action(.close) }.keyboardShortcut(.defaultAction)
    }

    private func progress(_ title: String, cancellable: Bool = true) -> some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView().controlSize(.regular)
            Text(title).font(.headline)
            Spacer()
            if cancellable {
                HStack {
                    Spacer()
                    Button("キャンセル") { action(.close) }.keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    private func message(_ title: String, icon: String, color: Color, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer(minLength: 0)
            HStack {
                Image(systemName: icon).foregroundStyle(color)
                Text(title)
            }
            .font(.title3.bold())
            Text(detail).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func controls<Buttons: View>(@ViewBuilder buttons: () -> Buttons) -> some View {
        HStack {
            Button("接続設定…") { action(.configure) }.buttonStyle(.link)
            Spacer()
            buttons()
        }
    }
}

private struct UpdateConnectionView: View {
    let note: String?
    let saved: Bool
    let action: (UpdateAction) -> Void
    @State private var secret = ""
    private var token: UpdateToken? { UpdateToken(secret) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("更新用の GitHub 接続").font(.headline)
            Text(note ?? (saved
                ? "この Mac にトークンを保存済みです。差し替える場合だけ新しいトークンを入力してください。"
                : "ログイン済みの GitHub CLI があれば登録は不要です。トークンを登録すると紅姫が直接接続します。"))
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Fine-grained token の対象は yama36/benihime のみ、権限は Contents の Read-only を選んでください。")
                .fixedSize(horizontal: false, vertical: true)
            SecureField("GitHub トークン（github_pat_…）", text: $secret)
                .textFieldStyle(.roundedBorder).controlSize(.large)
            Text(!secret.isEmpty && token == nil
                 ? "github_pat_ で始まるトークンを入力してください。"
                 : "接続と署名の確認後、この Mac のキーチェーンに保存します。")
                .font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack {
                if saved {
                    Button("保存済みトークンを削除…") { secret = ""; action(.forget) }.buttonStyle(.link)
                } else {
                    Button("GitHub CLI で再確認") { secret = ""; action(.check) }.buttonStyle(.link)
                }
                Spacer()
                Button("閉じる") { secret = ""; action(.close) }.keyboardShortcut(.cancelAction)
                Button("確認して保存") {
                    guard let token else { return }
                    secret = ""
                    action(.save(token))
                }
                .keyboardShortcut(.defaultAction).disabled(token == nil)
            }
        }
    }
}
