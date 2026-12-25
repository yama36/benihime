import AppKit
import BenihimeCore
import UniformTypeIdentifiers

/// Manual updates only. Download/verification runs off the main thread so
/// the menu, thermal shutoff and keyboard filter continue to work.
@MainActor
final class AppUpdater {
    private(set) var checking = false
    var canInstall: () -> Bool = { true }
    var onChange: (() -> Void)?

    func check(file: URL? = nil) {
        guard !checking else { return }
        checking = true
        onChange?()
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws -> VerifiedUpdate in
                    if let file { return try VerifiedUpdate(file: file) }
                    return try UpdateSource.latest()
                }
            }.value
            guard let self else { return }
            self.checking = false
            self.onChange?()
            switch result {
            case let .success(update): self.offer(update)
            case .failure(UpdateError.github): self.chooseSource()
            case let .failure(error): self.report("アップデートを確認できません", error.localizedDescription)
            }
        }
    }

    private func alert(_ title: String, _ message: String) -> NSAlert {
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = message
        NSApp.activate()
        return dialog
    }

    private func report(_ title: String, _ message: String) {
        let dialog = alert(title, message)
        dialog.addButton(withTitle: "閉じる")
        dialog.runModal()
    }

    private func chooseSource() {
        let dialog = alert("更新ファイルを開く",
            "GitHub CLI から最新の配布版を取得できませんでした。ブラウザで非公開リポジトリを読めるアカウントにログインし、ダウンロードした .benihimeupdate ファイルを開いてください。")
        dialog.addButton(withTitle: "ブラウザで取得")
        dialog.addButton(withTitle: "ファイルを選択…")
        dialog.addButton(withTitle: "キャンセル").keyEquivalent = "\u{1b}"
        switch dialog.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(UpdateSource.browserURL)
        case .alertSecondButtonReturn:
            chooseFile()
        default: break
        }
    }

    func chooseFile() {
        guard !checking else { return }
        let panel = NSOpenPanel()
        panel.title = "署名付きの benihime 更新ファイルを選択"
        panel.prompt = "確認"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(exportedAs: "com.github.yama36.benihime.update", conformingTo: .data)]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url { check(file: url) }
    }

    private func offer(_ update: VerifiedUpdate) {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let installed = ReleaseVersion(version) else {
            report("アップデートを確認できません", UpdateError.version.localizedDescription)
            return
        }
        guard update.version > installed else {
            report("更新はありません", "使用中のバージョンは \(installed) です。確認した配布版は \(update.version) です。")
            return
        }
        let dialog = alert("benihime \(update.version) に更新しますか？",
            "現在のバージョンは \(installed) です。紅姫の更新用署名を確認しました。作業を保存して蓋を開けたまま、標準インストーラで管理者認証を行ってください。更新中は仮想画面が一度止まります。")
        dialog.addButton(withTitle: "インストーラを開く")
        dialog.addButton(withTitle: "あとで").keyEquivalent = "\u{1b}"
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        guard canInstall(), ClamshellStateReader.isClosed() == false else {
            report("今は更新できません", "蓋を開け、動作テストやスリープ操作が終わってから、もう一度お試しください。")
            return
        }
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let package = try update.stage(after: installed, in: folder)
            // Leave the file in the per-user temporary area until Installer
            // has finished replacing this app. Never invoke sudo or a shell.
            let installer = URL(fileURLWithPath: "/System/Library/CoreServices/Installer.app")
            NSWorkspace.shared.open([package], withApplicationAt: installer, configuration: .init()) { [weak self] _, error in
                if error != nil {
                    try? FileManager.default.removeItem(at: folder)
                    DispatchQueue.main.async {
                        self?.report("更新できません", "macOS のインストーラを開けませんでした。")
                    }
                }
            }
        } catch {
            try? manager.removeItem(at: folder)
            report("更新できません", UpdateError.installer.localizedDescription)
        }
    }
}
