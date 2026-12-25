import AppKit
import BenihimeCore

let options = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
if options == ["--status"] {
    print("MacBook: \(SleepStateReader.hasInternalBattery() ? "yes" : "no")")
    print("SleepDisabled: \(SleepStateReader.isDisabled().map { $0 ? "1" : "0" } ?? "unknown")")
    print("AppleClamshellState: \(ClamshellStateReader.isClosed().map { $0 ? "closed" : "open" } ?? "unknown")")
    print("CGVirtualDisplay API: \(DisplaySession.apiAvailable ? "available" : "unsupported")")
    exit(0)
}
if !options.isEmpty {
    print("使い方  benihime [--status]\n--status  設定や画面を変更せずに動作環境を確認します。")
    exit(options == ["--help"] || options == ["-h"] ? 0 : 64)
}
guard getuid() != 0, geteuid() != 0, SleepStateReader.hasInternalBattery() else {
    fputs("benihime は内蔵バッテリーのある MacBook の一般ユーザー専用です。\n", stderr)
    exit(0)
}
guard let lock = SessionLock() else {
    fputs("benihime は起動済みか、起動用ファイルを作成できません。\n", stderr)
    exit(0)
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime((delegate, lock)) { app.run() }
}
