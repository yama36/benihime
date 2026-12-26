import SwiftUI

/// The open window gets new values from the app's existing status updates.
/// It never starts a timer or changes any setting on its own.
struct WarningView: View {
    let warnings: [StatusWarning]
    let checking: Bool
    let lastManualCheck: Date?
    let recheck: () -> Void
    let perform: (StatusWarning.Action) -> Void
    let close: () -> Void

    private var resolved: Bool { warnings.isEmpty && !checking }

    var summary: String {
        if resolved { return "現在、紅姫からの警告はありません。" }
        if checking { return "状態を確認しています…" }
        if let lastManualCheck {
            let time = lastManualCheck.formatted(date: .omitted, time: .standard)
            return "\(time) に再確認しました。警告が \(warnings.count) 件残っています。"
        }
        return "確認が必要な項目が \(warnings.count) 件あります。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: resolved ? "checkmark.circle.fill" :
                    (warnings.isEmpty ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill"))
                    .font(.system(size: 23))
                    .foregroundStyle(resolved ? Color.green : warnings.isEmpty ? .secondary : .orange)
                    .frame(width: 40, height: 40)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(resolved ? "警告は解消しました" : warnings.isEmpty ? "状態を確認中…" : "警告の原因と対処")
                        .font(.title2.bold())
                    Text(summary).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !warnings.isEmpty {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(warnings) { warning in
                            if warning.id != warnings.first?.id { Divider() }
                            VStack(alignment: .leading, spacing: 8) {
                                Text(warning.title).font(.headline)
                                Text(warning.instruction).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                                if let action = warning.action {
                                    HStack(spacing: 16) {
                                        if action == .accessibility {
                                            Button("アクセシビリティ設定を開く…") { perform(.accessibility) }
                                            Button("Finder で紅姫を表示") { perform(.revealApp) }
                                        } else {
                                            Button("使い方と復旧手順を開く") { perform(action) }
                                        }
                                    }
                                    .buttonStyle(.link)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(.trailing, 10)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: warnings.count == 1 ? 144 : 292)
            }
            Divider()
            HStack {
                if !warnings.isEmpty {
                    Button("状態を再確認") { recheck() }.disabled(checking)
                }
                if checking { ProgressView().controlSize(.small) }
                Spacer()
                Button("閉じる") { close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 478, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
