import BenihimeCore
import SwiftUI

/// Edits stay local until Save. Cancelling never changes an active timer.
struct AutoOffView: View {
    @State private var draft: AutoOffSettings
    let finish: (AutoOffSettings?) -> Void

    init(settings: AutoOffSettings, finish: @escaping (AutoOffSettings?) -> Void) {
        _draft = State(initialValue: settings)
        self.finish = finish
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 26)).foregroundStyle(.pink)
                    .frame(width: 40, height: 40)
                    .background(.pink.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text("自動 OFF").font(.title2.bold())
                    Text("どちらかの条件でスリープ防止と仮想画面を停止します。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("自動 OFF", isOn: $draft.enabled).toggleStyle(.switch).labelsHidden()
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("macOS の熱状態")
                        Spacer()
                        Picker("熱状態", selection: $draft.heat) {
                            Text("使わない").tag(HeatLevel?.none)
                            ForEach(AutoOffSettings.heatLevels, id: \.self) { heat in
                                Text(heat == .critical ? "非常に高い" : "\(heat.description)以上")
                                    .tag(Optional(heat))
                            }
                        }
                        .labelsHidden().frame(width: 192, alignment: .trailing)
                    }
                    HStack {
                        Text("「やや高い」の継続時間")
                        Spacer()
                        Picker("継続時間", selection: $draft.warmSeconds) {
                            ForEach(AutoOffSettings.durations, id: \.self) { seconds in
                                Text(seconds == 0 ? "すぐ" : "\(seconds) 秒").tag(seconds)
                            }
                        }
                        .labelsHidden().frame(width: 192, alignment: .trailing)
                    }
                    .disabled(draft.heat != .fair)
                    Text(thermalExplanation)
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 34, alignment: .topLeading)
                    Divider()
                    HStack {
                        Text("バッテリー駆動時の残量")
                        Spacer()
                        Picker("バッテリー残量", selection: $draft.batteryPercent) {
                            Text("使わない").tag(Int?.none)
                            ForEach(AutoOffSettings.batteryLevels, id: \.self) { percent in
                                Text("\(percent)% 以下").tag(Optional(percent))
                            }
                        }
                        .labelsHidden().frame(width: 192, alignment: .trailing)
                    }
                    Text("電源アダプタの使用中は残量で停止しません。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .padding(10)
            }
            .disabled(!draft.enabled)

            if !draft.isValid {
                Text("条件を 1 つ以上選ぶか、自動 OFF を無効にしてください。")
                    .foregroundStyle(.red)
            } else {
                Text(draft.enabled
                     ? "保存後すぐに判定を始めます。自動 OFF 後の再開は手動です。"
                     : "熱状態や残量が変化しても、benihime は自動停止しません。")
                    .foregroundStyle(.secondary)
            }
            Label("カバンに入れる前には、必ず Air をスリープさせてください。", systemImage: "bag")
                .font(.callout)
            HStack {
                Button("初期値に戻す") { draft = AutoOffSettings() }
                Spacer()
                Button("キャンセル") { finish(nil) }.keyboardShortcut(.cancelAction)
                Button("保存") { finish(draft) }.keyboardShortcut(.defaultAction).disabled(!draft.isValid)
            }
        }
        .padding(22)
        .frame(width: 510, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var thermalExplanation: String {
        switch draft.heat {
        case .fair:
            return "「やや高い」は蓋を閉じている間だけ判定します。「高い」「非常に高い」では蓋の状態にかかわらずすぐに停止します。"
        case .serious: return "「高い」「非常に高い」で、蓋の状態にかかわらずすぐに停止します。"
        case .critical: return "「非常に高い」で、蓋の状態にかかわらずすぐに停止します。"
        default: return "熱状態はメニューバーで確認できます。"
        }
    }
}
