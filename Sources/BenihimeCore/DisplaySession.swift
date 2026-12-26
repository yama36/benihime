import BenihimeDisplay
import CoreGraphics
import Foundation

/// Logical dimensions determine window and text sizes. The backing raster
/// can be twice as wide and tall, including on a scaled Retina desktop.
struct VirtualDisplaySpec: Equatable {
    let width: UInt32
    let height: UInt32
    let scale: UInt32

    init?(width: Int, height: Int, pixelWidth: Int, pixelHeight: Int) {
        guard (1...4096).contains(width), (1...4096).contains(height) else { return nil }
        if pixelWidth == width && pixelHeight == height { scale = 1 }
        else if pixelWidth == width * 2 && pixelHeight == height * 2 { scale = 2 }
        else { return nil }
        self.width = UInt32(width)
        self.height = UInt32(height)
    }

    func matches(_ size: CGSize) -> Bool {
        size.width == CGFloat(width) && size.height == CGFloat(height)
    }

    func make<Screen>(_ create: (UInt32, UInt32, UInt32, Double) -> Screen?) -> Screen? {
        create(width, height, scale, 30) ?? create(width, height, scale, 60)
    }
}

public enum DisplayState: Equatable {
    case off, preparing, mirrored, standalone, extended
    case unsupported, unavailable, notDrawing, sizeMismatch, mirrorFailed, assertionFailed, releaseFailed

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
        case .sizeMismatch: return "仮想画面のサイズが一致しません"
        case .mirrorFailed: return "ミラーリングできません · 画面設定を確認"
        case .assertionFailed: return "画面の消灯を防止できません"
        case .releaseFailed: return "画面の消灯防止を解除できません"
        }
    }
}

enum DisplayRoute: Equatable {
    case disconnected, inactive, standalone, mirrored, extended, sizeMismatch
    case needsMirror(panel: CGDirectDisplayID)
}

protocol DisplayDriver: AnyObject {
    var available: Bool { get }
    var connected: Bool { get }
    var virtualID: CGDirectDisplayID? { get }
    func currentPanelMode() -> VirtualDisplaySpec?
    func connect(matching mode: VirtualDisplaySpec) -> Bool
    func route() -> DisplayRoute
    func mirror(panel: CGDirectDisplayID) -> Bool
    func disconnect()
}

/// All operations run on the main thread. ARC keeps the private display alive
/// only until OFF or termination. Never change an unrelated mirror set.
final class MacDisplayDriver: DisplayDriver {
    private var screen: (display: BHVirtualScreen, mode: VirtualDisplaySpec)?
    var available: Bool { BHVirtualScreen.available }
    var connected: Bool { screen != nil }

    var virtualID: CGDirectDisplayID? { screen?.display.displayID }

    static func isDrawing(_ id: CGDirectDisplayID) -> Bool {
        CGDisplayIsOnline(id) != 0 && CGDisplayIsActive(id) != 0 &&
            CGDisplayIsAsleep(id) == 0 && !CGDisplayBounds(id).isEmpty
    }

    static func onlineDisplays() -> [CGDirectDisplayID]? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success,
              count < ids.count else { return nil }
        return Array(ids.prefix(Int(count)))
    }

    func currentPanelMode() -> VirtualDisplaySpec? {
        guard let panels = Self.onlineDisplays()?.filter({ CGDisplayIsBuiltin($0) != 0 }),
              panels.count == 1, let panel = panels.first,
              let mode = CGDisplayCopyDisplayMode(panel),
              let spec = VirtualDisplaySpec(width: mode.width, height: mode.height,
                                            pixelWidth: mode.pixelWidth, pixelHeight: mode.pixelHeight),
              spec.matches(CGDisplayBounds(panel).size) else { return nil }
        return spec
    }

    func connect(matching mode: VirtualDisplaySpec) -> Bool {
        if let screen { return screen.mode == mode }
        guard let display = mode.make({
            BHVirtualScreen(width: $0, height: $1, scale: $2, refreshRate: $3)
        }) else { return false }
        screen = (display, mode)
        return true
    }

    func route() -> DisplayRoute {
        guard let screen, let id = virtualID, let ids = Self.onlineDisplays(),
              ids.contains(id), CGDisplayIsOnline(id) != 0 else { return .disconnected }
        guard Self.isDrawing(id) else { return .inactive }
        guard screen.mode.matches(CGDisplayBounds(id).size) else { return .sizeMismatch }

        let others = ids.filter { $0 != id }
        if others.isEmpty { return .standalone }
        guard others.count == 1, let panel = others.first,
              CGDisplayIsBuiltin(panel) != 0 else { return .extended }
        let panelActive = CGDisplayIsActive(panel) != 0 && CGDisplayIsAsleep(panel) == 0
        if panelActive && !screen.mode.matches(CGDisplayBounds(panel).size) {
            return .sizeMismatch
        }
        if CGDisplayMirrorsDisplay(panel) == id || CGDisplayMirrorsDisplay(id) == panel {
            return .mirrored
        }
        if !panelActive { return .standalone }
        guard CGDisplayIsInMirrorSet(panel) == 0, CGDisplayIsInMirrorSet(id) == 0 else {
            return .extended
        }
        return .needsMirror(panel: panel)
    }

    func mirror(panel: CGDirectDisplayID) -> Bool {
        // Check the topology again in case the user connected an external
        // monitor between inspection and the configuration transaction.
        guard let id = virtualID, route() == .needsMirror(panel: panel) else { return false }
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
    public static var panelControlAvailable: Bool { MacPanelDriver.canConfigure }
    public static var brightnessControlAvailable: Bool { MacPanelDriver.canAdjustBrightness }
    public private(set) var state: DisplayState = .off
    public var virtualMode: String? {
        guard let id = driver.virtualID, let mode = CGDisplayCopyDisplayMode(id) else { return nil }
        let rate = mode.refreshRate > 0 && mode.refreshRate < 1000 ? " · \(Int(mode.refreshRate.rounded())) Hz" : ""
        return "\(mode.width) × \(mode.height)\(rate)"
    }
    public private(set) var panelState: PanelState = .normal
    private let panel: PanelSession?
    private let driver: DisplayDriver
    private let assertion: DisplayAwakeAssertion
    private var requestedMode: VirtualDisplaySpec?
    private var modeSettlesAt: TimeInterval = 0
    private var missingSince: TimeInterval?
    private var reconnectAt: TimeInterval = 0
    private var mirrorAttempt: TimeInterval?

    public convenience init() {
        self.init(driver: MacDisplayDriver(), assertion: DisplayAwakeAssertion(),
                  panel: PanelSession(driver: MacPanelDriver(), defaults: .standard))
    }

    init(driver: DisplayDriver, assertion: DisplayAwakeAssertion, panel: PanelSession? = nil) {
        self.panel = panel
        self.driver = driver
        self.assertion = assertion
    }

    @discardableResult
    public func update(
        enabled: Bool, lidClosed: Bool? = nil, now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> DisplayState {
        let closing = enabled && lidClosed == true
        if !closing {
            panel?.restore(open: lidClosed == false, endCycle: !enabled || lidClosed == false, now: now)
        }
        let output = refresh(enabled: enabled, now: now)
        state = output.state
        if closing {
            if let id = output.drawingVirtual {
                panel?.close(keeping: id, now: now)
            } else {
                // A vanished or non-drawing virtual screen is never a
                // reason to leave the only physical screen disabled.
                panel?.restore(open: false, endCycle: false, now: now)
            }
        }
        // A mismatch must not change the MacBook's resolution or repeatedly
        // attach a second desktop. Keep the last drawing output until reopen.
        if state == .sizeMismatch && lidClosed == false && (panel?.state ?? .normal) == .normal &&
            (!driver.connected || driver.currentPanelMode() != nil) {
            if driver.connected { driver.disconnect() }
            assertion.setActive(false)
        }
        panelState = panel?.state ?? .normal
        if enabled && lidClosed == nil && panelState == .normal { panelState = .sensorUnknown }
        return state
    }

    // A virtual desktop can be drawing even if its mirrored output is not
    // ready. Only loss of the desktop itself should cancel panel dimming.
    private func refresh(
        enabled: Bool, now: TimeInterval
    ) -> (state: DisplayState, drawingVirtual: CGDirectDisplayID?) {
        guard enabled else {
            if driver.connected { driver.disconnect() }
            requestedMode = nil
            missingSince = nil
            reconnectAt = 0
            mirrorAttempt = nil
            return (assertion.setActive(false) ? .off : .releaseFailed, nil)
        }
        if state == .sizeMismatch { return (.sizeMismatch, nil) }
        guard assertion.setActive(true) else { return (.assertionFailed, nil) }
        guard driver.available else { return (.unsupported, nil) }
        if !driver.connected {
            guard now >= reconnectAt else { return (.unavailable, nil) }
            // Retain the original size for a reconnect with the lid shut.
            if requestedMode == nil { requestedMode = driver.currentPanelMode() }
            guard let requestedMode, driver.connect(matching: requestedMode) else {
                reconnectAt = now + 30
                return (.unavailable, nil)
            }
            modeSettlesAt = now + 2
            mirrorAttempt = nil
            missingSince = nil
        }
        let route = driver.route()
        if route != .disconnected { missingSince = nil }
        switch route {
        case .disconnected:
            // A new display may take a moment to appear in WindowServer.
            let start = missingSince ?? now
            missingSince = start
            guard now - start >= 6 else { return (.preparing, nil) }
            driver.disconnect()
            reconnectAt = now + 10
            return (.unavailable, nil)
        case .inactive: return (.notDrawing, nil)
        case .sizeMismatch:
            // Allow the requested mode to settle without mirroring a
            // transient WindowServer default, even for a single frame.
            return (now < modeSettlesAt ? .preparing : .sizeMismatch, nil)
        case .mirrored, .standalone:
            mirrorAttempt = nil
            return (route == .mirrored ? .mirrored : .standalone, driver.virtualID)
        case .extended: return (.extended, driver.virtualID)
        case .needsMirror(let id):
            // Give an in-flight detach a chance to settle before mirroring again.
            if panel?.isDisabling(id, now: now) == true { return (.preparing, driver.virtualID) }
            if let attempted = mirrorAttempt, now < attempted + 30 {
                let pending = now < attempted + 4 && state == .preparing
                return (pending ? .preparing : .mirrorFailed, driver.virtualID)
            }
            mirrorAttempt = now
            return (driver.mirror(panel: id) ? .preparing : .mirrorFailed, driver.virtualID)
        }
    }
}
