import AppKit
import BenihimeCore

let options = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
// The bundled uninstaller runs this as the console user, never as root.
if options == ["--forget-update-access"] {
    guard getuid() != 0, geteuid() == getuid() else { exit(1) }
    do {
        try LegacyUpdateAccess.remove()
        exit(0)
    } catch {
        fputs(UpdateError.keychain.localizedDescription + "\n", stderr)
        exit(1)
    }
}

// Diagnostics exercise the same verifier as the menu without launching
// the app, installing a package or making power / keyboard changes.
if options == ["--check-update"] {
    Task.detached {
        do {
            guard case let .downloaded(update) = try await UpdateSource.check(installed: nil)
            else { throw UpdateError.release }
            print("Verified benihime \(update.version) (\(update.package.count) bytes)")
            exit(0)
        } catch {
            fputs((error as? UpdateError ?? .network).localizedDescription + "\n", stderr)
            exit(1)
        }
    }
    dispatchMain()
}
if options.count == 2 && options.first == "--verify-update" {
    do {
        let update = try VerifiedUpdate(file: URL(fileURLWithPath: options[1]))
        print("Verified benihime \(update.version) (\(update.package.count) bytes)")
        exit(0)
    } catch {
        fputs(error.localizedDescription + "\n", stderr)
        exit(1)
    }
}
if options == ["--status"] {
    print("MacBook: \(SleepStateReader.hasInternalBattery() ? "yes" : "no")")
    let preferences = Preferences()
    print("CapsLockLink: \(preferences.capsLockLinked ? "on" : "off")")
    print("CapsLock: \(MacCapsLock().read().map { $0 ? "on" : "off" } ?? "unavailable")")
    print("AutoOff: \(preferences.autoOff.summary)")
    print("Stop: \(preferences.stopReason?.rawValue ?? "none")")
    print("Heat: \(HeatLevel(ProcessInfo.processInfo.thermalState).rawValue)")
    print("Battery: \(BatteryState.current()?.description ?? "unknown")")
    print("LowPowerMode: \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off")")
    print("SleepDisabled: \(SleepStateReader.isDisabled().map { $0 ? "1" : "0" } ?? "unknown")")
    print("AppleClamshellState: \(ClamshellStateReader.isClosed().map { $0 ? "closed" : "open" } ?? "unknown")")
    print("CGVirtualDisplay API: \(DisplaySession.apiAvailable ? "available" : "unsupported")")
    print("Internal display API: \(DisplaySession.panelControlAvailable ? "available" : "unsupported")")
    print("Brightness API: \(DisplaySession.brightnessControlAvailable ? "available" : "unsupported")")
    exit(0)
}
// Executed from the staged update as the console user. Never acquire the
// installed copy's session lock, start the GUI or change the power state.
if options == ["--request-update-quit"] {
    guard getuid() != 0, getuid() == geteuid(), SleepStateReader.hasInternalBattery() else { exit(1) }
    exit(UpdateHandoff.requestQuit() ? 0 : 1)
}
let restoring = options == ["--restore-brightness"]
if !options.isEmpty && !restoring {
    print("""
    使い方  benihime [--status | --restore-brightness | --check-update | --verify-update FILE | --forget-update-access]
    --status  設定や画面を変更せずに動作環境を確認します。
    --restore-brightness  終了後、蓋を開けた状態で内蔵画面の輝度を復旧します。
    --check-update  最新の更新ファイルを取得して検証します。
    --verify-update FILE  ローカルの更新ファイルを検証します。
    --forget-update-access  この Mac に保存した旧版の更新用トークンを削除します。
    """)
    exit(options == ["--help"] || options == ["-h"] ? 0 : 64)
}
guard getuid() != 0, geteuid() != 0, SleepStateReader.hasInternalBattery() else {
    fputs("benihime は内蔵バッテリーのある MacBook の一般ユーザー専用です。\n", stderr)
    exit(restoring ? 1 : 0)
}
guard let lock = SessionLock() else {
    fputs("benihime は起動済みか、起動用ファイルを作成できません。\n", stderr)
    exit(restoring ? 1 : 0)
}
if restoring {
    guard ClamshellStateReader.isClosed() == false else { exit(1) }
    let display = DisplaySession()
    display.update(enabled: false, lidClosed: false)
    exit(display.panelState == .normal ? 0 : 1)
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime((delegate, lock)) { app.run() }
}
