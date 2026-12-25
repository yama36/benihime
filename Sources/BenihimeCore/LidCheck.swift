import Foundation

/// Only an explicit test records samples. No screenshots, window titles, URLs,
/// device IDs or keystrokes. The random ID pairs this recording with one tab.
public struct LidCheck: Encodable {
    public struct Sample: Encodable {
        let time: Int64
        let closed: Bool?
        let awake: Bool
        let screen: Bool
        let panel: PanelState
        let heat: HeatLevel
    }

    private enum CodingKeys: String, CodingKey { case format, session, samples }

    public let format = "benihime/3"
    public let session = UUID().uuidString
    private(set) var samples: [Sample] = []
    private var sawClosed = false
    private var reopenedAt: Int64?

    public init() {}

    public var pageURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("benihime-\(session).html")
    }

    public mutating func record(
        closed: Bool?, awake: Bool, screen: Bool, panel: PanelState,
        heat: HeatLevel, at date: Date = Date()
    ) -> Bool {
        let time = Int64(date.timeIntervalSince1970 * 1000)
        samples.append(Sample(time: time, closed: closed, awake: awake, screen: screen, panel: panel, heat: heat))
        if closed == true { sawClosed = true }
        if sawClosed && closed == false {
            // Allow WindowServer to bring the panel back and re-mirror.
            let start = reopenedAt ?? time
            reopenedAt = start
            if (panel == .normal && screen) || time - start >= 10_000 { return true }
        }
        return samples.count >= 301 ||
            time - (samples.first?.time ?? time) >= 300_000
    }

    public func save(in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        let file = directory.appendingPathComponent("lid-check.json")
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
        return file
    }
}
