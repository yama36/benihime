import BenihimeCore
import SwiftUI

struct UpdateView: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        UpdateContent(screen: updater.screen, installed: updater.installedVersion) { action in
            switch action {
            case .close: updater.close()
            case .check: updater.check()
            case .install: updater.install()
            }
        }
    }
}

enum UpdateAction {
    case close, check, install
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
            }
            Divider()
            switch screen {
            case .working(let phase):
                progress(phase.rawValue)
            case .opening:
                progress("macOS のインストーラを開いています…", cancellable: false)
            case let .current(version):
                message("更新はありません", icon: "checkmark.circle.fill", color: .green,
                        detail: installed == version.description ? "バージョン \(version) をお使いです。" :
                            "確認したバージョン \(version) は、現在お使いの版より前のものです。")
                controls { closeButton }
            case let .ready(update):
                message("バージョン \(update.version) に更新できます", icon: "checkmark.shield.fill", color: .green,
                        detail: "署名を確認しました。作業を保存し、蓋を開けたまま認証してください。benihime の終了を求められたら終了して続けます。更新後はスリープ防止が OFF で起動します。")
                controls {
                    Button("あとで") { action(.close) }.keyboardShortcut(.cancelAction)
                    Button("アップデートする") { action(.install) }.keyboardShortcut(.defaultAction)
                }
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
        .frame(width: 458, height: 280, alignment: .topLeading)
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
            Spacer()
            buttons()
        }
    }
}
