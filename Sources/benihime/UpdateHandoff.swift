import AppKit

protocol UpdateApplication: AnyObject {
    var bundleIdentifier: String? { get }
    var bundleURL: URL? { get }
    var executableURL: URL? { get }
    var processIdentifier: pid_t { get }
    func terminate() -> Bool
}

extension NSRunningApplication: UpdateApplication {}

/// Installer normally closes the previous copy through must-close. A copy
/// reopened in Finder or System Settings may outlive the login service.
enum UpdateHandoff {
    static let identifier = "com.github.yama36.benihime"

    static func requestQuit() -> Bool {
        guard getuid() != 0, getuid() == geteuid() else { return false }
        return requestQuit(
            applications: NSRunningApplication.runningApplications(withBundleIdentifier: identifier),
            home: FileManager.default.homeDirectoryForCurrentUser, caller: getpid()
        )
    }

    static func requestQuit(applications: [UpdateApplication], home: URL, caller: pid_t) -> Bool {
        let bundle = home.appendingPathComponent("Applications/benihime.app", isDirectory: true)
        let executable = bundle.appendingPathComponent("Contents/MacOS/benihime")
        let targets = applications.filter {
            $0.processIdentifier > 0 && $0.processIdentifier != caller &&
                $0.bundleIdentifier == identifier &&
                $0.bundleURL?.standardizedFileURL.path == bundle.standardizedFileURL.path &&
                $0.executableURL?.standardizedFileURL.path == executable.standardizedFileURL.path
        }
        guard targets.count == 1, let target = targets.first else { return false }
        // A successful request does not mean the app has finished restoring
        // power and brightness. The installer separately waits for exit.
        return target.terminate()
    }
}
