import BenihimeDisplay
import CoreGraphics
import Foundation

public enum DisplayState: Equatable {
    case off, preparing, mirrored, standalone, extended
    case unsupported, unavailable, notDrawing, mirrorFailed, assertionFailed, releaseFailed

    public var ready: Bool {
        self == .mirrored || self == .standalone
    }

    public var needsAttention: Bool {
        !ready && self != .off && self != .preparing
    }

    public var description: String {
        switch self {
        case .off: return "仮想画面　OFF"
        case .preparing: return "仮想画面を準備中…"
        case .mirrored: return "仮想画面　ミラーリング中"
        case .standalone: return "仮想画面　単独で動作中"
        case .extended: return "仮想画面　拡張中 · 操作先を確認"
        case .unsupported: return "仮想画面の API が利用できません"
        case .unavailable: return "仮想画面を接続できません"
        case .notDrawing: return "仮想画面の描画を確認できません"
        case .mirrorFailed: return "ミラーリングできません · 画面設定を確認"
        case .assertionFailed: return "画面の消灯を防止できません"
        case .releaseFailed: return "画面の消灯防止を解除できません"
        }
    }
}

enum DisplayRoute: Equatable {
    case disconnected, inactive, standalone, mirrored, extended
    case needsMirror(panel: CGDirectDisplayID)
}

protocol DisplayDriver: AnyObject {
    var available: Bool { get }
    var connected: Bool { get }
    func connect() -> Bool
    func route() -> DisplayRoute
    func mirror(panel: CGDirectDisplayID) -> Bool
    func disconnect()
}

/// All operations run on the main thread. ARC keeps the private display alive
/// only until OFF or termination. Never change an unrelated mirror set.
final class MacDisplayDriver: DisplayDriver {
    private var screen: BHVirtualScreen?
    var available: Bool { BHVirtualScreen.available }
    var connected: Bool { screen != nil }

    private static func onlineDisplays() -> [CGDirectDisplayID]? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return nil }
        return Array(ids.prefix(Int(count)))
    }

    func connect() -> Bool {
        guard screen == nil else { return true }
        // Match the user's logical desktop size in HiDPI. If the app restarts
        // with the lid shut, there may be no built-in display to query.
        let panel = Self.onlineDisplays()?.first { CGDisplayIsBuiltin($0) != 0 }
        let mode = panel.flatMap { CGDisplayCopyDisplayMode($0) }
        let width = mode?.width ?? 1440
        let height = mode?.height ?? 900
        let valid = (800...4096).contains(width) && (600...4096).contains(height)
        screen = BHVirtualScreen(width: valid ? UInt32(width) : 1440, height: valid ? UInt32(height) : 900)
        return connected
    }

    func route() -> DisplayRoute {
        guard let id = screen?.displayID, let ids = Self.onlineDisplays(),
              ids.contains(id), CGDisplayIsOnline(id) != 0 else { return .disconnected }
        guard CGDisplayIsActive(id) != 0, CGDisplayIsAsleep(id) == 0,
              !CGDisplayBounds(id).isEmpty else { return .inactive }

        let others = ids.filter { $0 != id }
        if others.isEmpty { return .standalone }
        guard others.count == 1, let panel = others.first,
              CGDisplayIsBuiltin(panel) != 0 else { return .extended }
        if CGDisplayMirrorsDisplay(panel) == id || CGDisplayMirrorsDisplay(id) == panel {
            return .mirrored
        }
        if CGDisplayIsActive(panel) == 0 || CGDisplayIsAsleep(panel) != 0 { return .standalone }
        guard CGDisplayIsInMirrorSet(panel) == 0, CGDisplayIsInMirrorSet(id) == 0 else {
            return .extended
        }
        return .needsMirror(panel: panel)
    }

    func mirror(panel: CGDirectDisplayID) -> Bool {
        // Check the topology again in case the user connected an external
        // monitor between inspection and the configuration transaction.
        guard let id = screen?.displayID, route() == .needsMirror(panel: panel) else { return false }
        var transaction: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&transaction) == .success, let transaction else { return false }
        guard CGConfigureDisplayMirrorOfDisplay(transaction, panel, id) == .success else {
            CGCancelDisplayConfiguration(transaction)
            return false
        }
        return CGCompleteDisplayConfiguration(transaction, .forAppOnly) == .success
    }

    func disconnect() { screen = nil }
}

public final class DisplaySession {
    public static var apiAvailable: Bool { BHVirtualScreen.available }
    public private(set) var state: DisplayState = .off
    private let driver: DisplayDriver
    private let assertion: DisplayAwakeAssertion
    private var missingSince: TimeInterval?
    private var reconnectAt: TimeInterval = 0
    private var mirrorAttempt: TimeInterval?

    public convenience init() {
        self.init(driver: MacDisplayDriver(), assertion: DisplayAwakeAssertion())
    }

    init(driver: DisplayDriver, assertion: DisplayAwakeAssertion) {
        self.driver = driver
        self.assertion = assertion
    }

    @discardableResult
    public func update(enabled: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> DisplayState {
        state = refresh(enabled: enabled, now: now)
        return state
    }

    private func refresh(enabled: Bool, now: TimeInterval) -> DisplayState {
        guard enabled else {
            driver.disconnect()
            missingSince = nil
            reconnectAt = 0
            mirrorAttempt = nil
            return assertion.setActive(false) ? .off : .releaseFailed
        }
        guard assertion.setActive(true) else { return .assertionFailed }
        guard driver.available else { return .unsupported }
        if !driver.connected {
            guard now >= reconnectAt else { return .unavailable }
            guard driver.connect() else {
                reconnectAt = now + 30
                return .unavailable
            }
            mirrorAttempt = nil
            missingSince = nil
        }
        let route = driver.route()
        if route != .disconnected { missingSince = nil }
        if case .needsMirror(let panel) = route {
            // Avoid repeatedly reconfiguring a display if WindowServer
            // rejects the transaction or a full-screen app is using it.
            if let attempted = mirrorAttempt, now < attempted + 30 {
                return now < attempted + 4 && state == .preparing ? .preparing : .mirrorFailed
            }
            mirrorAttempt = now
            return driver.mirror(panel: panel) ? .preparing : .mirrorFailed
        }
        switch route {
        case .disconnected:
            // A new display may take a moment to appear in WindowServer.
            let start = missingSince ?? now
            missingSince = start
            guard now - start >= 6 else { return .preparing }
            driver.disconnect()
            reconnectAt = now + 10
            return .unavailable
        case .inactive: return .notDrawing
        case .mirrored: mirrorAttempt = nil; return .mirrored
        case .standalone: mirrorAttempt = nil; return .standalone
        case .extended: return .extended
        case .needsMirror: return .mirrorFailed
        }
    }
}
