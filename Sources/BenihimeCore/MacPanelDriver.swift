import CoreGraphics
import Foundation

enum PanelSnapshot: Equatable {
    case unknown, absent
    case present(id: CGDirectDisplayID, asleep: Bool, canDisable: Bool)

    /// Never pick a display from its position, size or "main" status.
    /// A mirror follower can be inactive while its backlight is still on.
    struct Output {
        let id: CGDirectDisplayID
        let builtIn: Bool
        let asleep: Bool
        let mirrorSource: CGDirectDisplayID
    }

    static func identify(_ outputs: [Output], keeping virtual: CGDirectDisplayID?) -> Self {
        guard !outputs.isEmpty, outputs.allSatisfy({ $0.id != kCGNullDirectDisplay }) else { return .unknown }
        if let virtual {
            guard let source = outputs.first(where: { $0.id == virtual }), !source.builtIn,
                  !source.asleep, source.mirrorSource == kCGNullDirectDisplay else { return .unknown }
        }
        let panels = outputs.filter(\.builtIn)
        guard let panel = panels.first else { return .absent }
        guard panels.count == 1, panel.id != virtual else { return .unknown }
        let canDisable = outputs.count == 2 && virtual != nil && panel.mirrorSource == virtual
        return .present(id: panel.id, asleep: panel.asleep, canDisable: canDisable)
    }
}

protocol PanelDriver: AnyObject {
    func snapshot(virtual: CGDirectDisplayID?) -> PanelSnapshot
    func disable(_ id: CGDirectDisplayID, keeping virtual: CGDirectDisplayID) -> Bool
    func enable(_ id: CGDirectDisplayID) -> Bool
    func brightness(_ id: CGDirectDisplayID) -> Float?
    func setBrightness(_ value: Float, on id: CGDirectDisplayID, keeping virtual: CGDirectDisplayID?) -> Bool
}

/// Keep the libraries loaded for the lifetime of their function pointers.
/// An OS without these symbols can still run the virtual display.
final class MacPanelDriver: PanelDriver {
    private typealias ConfigureEnabled = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Bool) -> CGError
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let configure = load("SkyLight", "CGSConfigureDisplayEnabled", as: ConfigureEnabled.self)
    private static let get = load("DisplayServices", "DisplayServicesGetBrightness", as: GetBrightness.self)
    private static let set = load("DisplayServices", "DisplayServicesSetBrightness", as: SetBrightness.self)
    static var canConfigure: Bool { configure != nil }
    static var canAdjustBrightness: Bool { Self.get != nil && Self.set != nil }

    private static func load<T>(_ library: String, _ name: String, as: T.Type) -> T? {
        let path = "/System/Library/PrivateFrameworks/\(library).framework/\(library)"
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL),
              let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: T.self)
    }

    func snapshot(virtual: CGDirectDisplayID?) -> PanelSnapshot {
        guard let ids = MacDisplayDriver.onlineDisplays(),
              ids.allSatisfy({ CGDisplayIsOnline($0) != 0 }) else { return .unknown }
        if let virtual, !ids.contains(virtual) || !MacDisplayDriver.isDrawing(virtual) { return .unknown }
        let outputs = ids.map { id in
            PanelSnapshot.Output(
                id: id, builtIn: CGDisplayIsBuiltin(id) != 0,
                asleep: CGDisplayIsAsleep(id) != 0 ||
                    (CGDisplayIsActive(id) == 0 && CGDisplayIsInMirrorSet(id) == 0),
                mirrorSource: CGDisplayMirrorsDisplay(id)
            )
        }
        return .identify(outputs, keeping: virtual)
    }

    func disable(_ id: CGDirectDisplayID, keeping virtual: CGDirectDisplayID) -> Bool {
        guard id != virtual, id != kCGNullDirectDisplay, ClamshellStateReader.isClosed() == true,
              snapshot(virtual: virtual) == .present(id: id, asleep: false, canDisable: true) else { return false }
        return configure(id, enabled: false)
    }

    func enable(_ id: CGDirectDisplayID) -> Bool {
        // A disabled panel can disappear from the online list. The caller
        // supplies only an ID that this process successfully disabled.
        guard id != kCGNullDirectDisplay,
              CGDisplayIsOnline(id) == 0 || CGDisplayIsBuiltin(id) != 0 else { return false }
        return configure(id, enabled: true)
    }

    private func configure(_ id: CGDirectDisplayID, enabled: Bool) -> Bool {
        guard let configure = Self.configure else { return false }
        var transaction: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&transaction) == .success, let transaction else { return false }
        // Drop the physical follower and disable it atomically. The virtual
        // source must never be made a follower, even for one frame.
        if !enabled && CGConfigureDisplayMirrorOfDisplay(transaction, id, kCGNullDirectDisplay) != .success {
            CGCancelDisplayConfiguration(transaction)
            return false
        }
        guard configure(transaction, id, enabled) == .success else {
            CGCancelDisplayConfiguration(transaction)
            return false
        }
        return CGCompleteDisplayConfiguration(transaction, .forAppOnly) == .success
    }

    func brightness(_ id: CGDirectDisplayID) -> Float? {
        guard let get = Self.get, Self.canAdjustBrightness,
              CGDisplayIsOnline(id) != 0, CGDisplayIsBuiltin(id) != 0 else { return nil }
        var value: Float = 0
        guard get(id, &value) == 0, (0...1).contains(value) else { return nil }
        return value
    }

    func setBrightness(_ value: Float, on id: CGDirectDisplayID, keeping virtual: CGDirectDisplayID?) -> Bool {
        guard let set = Self.set, (0...1).contains(value),
              case .present(let current, false, _) = snapshot(virtual: virtual), current == id else { return false }
        if value == 0 && (virtual == nil || ClamshellStateReader.isClosed() != true) { return false }
        return set(id, value) == 0
    }
}
