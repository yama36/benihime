import AppKit
import BenihimeCore
import SwiftUI
import UniformTypeIdentifiers

enum UpdateScreen {
    case working(UpdatePhase)
    case current(ReleaseVersion)
    case ready(VerifiedUpdate)
    case failure(String)
    case opening

    static func result(_ result: UpdateResult, installed: ReleaseVersion) -> Self {
        switch result {
        case let .current(version):
            return .current(version)
        case let .downloaded(update):
            guard update.version > installed else { return .current(update.version) }
            return .ready(update)
        }
    }
}

/// One user-initiated operation at a time. The progress window is nonmodal:
/// the menu, power management and automatic stops remain available.
@MainActor
final class AppUpdater: NSObject, NSWindowDelegate, ObservableObject {
    @Published private(set) var screen: UpdateScreen = .working(.checking) {
        didSet { onChange?() }
    }
    private var window: NSWindow?
    private var task: Task<Void, Never>? { didSet { onChange?() } }
    private let installed = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        .flatMap(ReleaseVersion.init)
    var checking: Bool {
        if case .opening = screen { return true }
        return task != nil
    }
    var canInstall: () -> Bool = { true }
    var onChange: (() -> Void)?
    var installedVersion: String { installed?.description ?? "不明" }

    @discardableResult
    func reveal() -> Bool {
        guard let window else { return false }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private func show(_ screen: UpdateScreen) {
        self.screen = screen
        guard !reveal() else { return }
        let host = NSHostingController(rootView: UpdateView(updater: self))
        let panel = NSWindow(contentViewController: host)
        panel.title = "紅姫のアップデート"
        panel.styleMask = [.titled, .closable]
        panel.isReleasedWhenClosed = false
        panel.setContentSize(host.view.fittingSize)
        panel.center()
        panel.delegate = self
        window = panel
        reveal()
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        task?.cancel()
        task = nil
        window = nil
        screen = .working(.checking)
    }

    func check(file: URL? = nil) {
        guard !checking else { reveal(); return }
        guard let installed else { show(.failure(UpdateError.version.localizedDescription)); return }
        show(.working(file == nil ? .checking : .verifying))
        task = Task { [weak self] in
            defer { if !Task.isCancelled { self?.task = nil } }
            do {
                let result: UpdateResult
                if let file {
                    let verified = try await Task.detached(priority: .userInitiated) {
                        try VerifiedUpdate(file: file)
                    }.value
                    result = .downloaded(verified)
                } else {
                    result = try await UpdateSource.check(installed: installed) { [weak self] phase in
                        await self?.progress(phase)
                    }
                }
                try Task.checkCancellation()
                self?.screen = .result(result, installed: installed)
            } catch {
                guard !Task.isCancelled else { return }
                let error = error as? UpdateError ?? .network
                self?.screen = .failure(error.localizedDescription)
            }
        }
    }

    private func progress(_ phase: UpdatePhase) {
        if !Task.isCancelled { screen = .working(phase) }
    }

    func chooseFile() {
        guard !checking else { reveal(); return }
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

    func install() {
        guard !checking, case let .ready(update) = screen, let installed, update.version > installed else { return }
        guard canInstall(), ClamshellStateReader.isClosed() == false else {
            let dialog = NSAlert()
            dialog.messageText = "今は更新できません"
            dialog.informativeText = "蓋を開け、動作テストやスリープ操作が終わってから、もう一度お試しください。"
            dialog.runModal()
            return
        }
        screen = .opening
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            screen = .failure(UpdateError.installer.localizedDescription)
            return
        }
        do {
            let package = try update.stage(after: installed, in: folder)
            // Use the same installer and OS authorization as the initial setup.
            // No sudo, no shell and no changes to macOS security settings.
            let installer = URL(fileURLWithPath: "/System/Library/CoreServices/Installer.app")
            NSWorkspace.shared.open([package], withApplicationAt: installer, configuration: .init()) { [weak self] _, error in
                if error != nil { try? FileManager.default.removeItem(at: folder) }
                DispatchQueue.main.async {
                    guard let self, case .opening = self.screen else { return }
                    if error != nil { self.screen = .failure(UpdateError.installer.localizedDescription) }
                    else { self.close() }
                }
            }
        } catch {
            try? manager.removeItem(at: folder)
            screen = .failure(UpdateError.installer.localizedDescription)
        }
    }
}
