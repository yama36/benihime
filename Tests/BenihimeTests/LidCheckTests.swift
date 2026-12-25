import Foundation
import JavaScriptCore
import Testing
@testable import BenihimeCore

struct LidCheckTests {
    private let first: Int64 = 1_750_000_000_000

    private func fixture(
        seconds: Int = 46, skip: Int = -1, awakeDrop: Int = -1,
        screenDrop: Int = -1, missing: Int = -1, panel: PanelState = .disabled, panelDrop: Int = -1,
        heat: HeatLevel = .nominal
    ) -> LidCheck {
        var check = LidCheck()
        for second in 0...seconds {
            if skip >= 0 && (skip...skip + 4).contains(second) { continue }
            let time = Date(timeIntervalSince1970: Double(first) / 1000 + Double(second))
            let closed: Bool? = second == missing ? nil : (second > 0 && second < seconds)
            let observed: PanelState = second == panelDrop ? .unverified : (closed == true ? panel : .normal)
            let done = check.record(
                closed: closed, awake: second != awakeDrop, screen: second != screenDrop, panel: observed, heat: heat, at: time
            )
            #expect(done == (second == seconds))
        }
        return check
    }

    // Exercise the exact in-page verifier with Swift's actual JSON output.
    private func judge(
        _ check: LidCheck, sameTab: Bool = true, frameGap: Bool = false, clickAt: Int? = 12
    ) throws -> Bool {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/index.html")
        let html = try String(contentsOf: source, encoding: .utf8)
        let script = try #require(html.components(separatedBy: "<script id=\"evaluate\">").last?
            .components(separatedBy: "</script>").first)
        let context = try #require(JSContext())
        context.exceptionHandler = { _, exception in
            Issue.record("JS error: \(exception?.toString() ?? "?")")
        }
        context.evaluateScript(script)
        let fn = try #require(context.objectForKeyedSubscript("checkRecording"))
        let data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(check))
        let frames = (0...46).filter { !(frameGap && (15...22).contains($0)) }.map { first + Int64($0 * 1000) }
        let clicks = clickAt.map { [first + Int64($0 * 1000)] } ?? []
        let result = try #require(fn.call(withArguments: [data, sameTab ? check.session : "other", frames, clicks]))
        return result.forProperty("ok").toBool()
    }

    @Test func verifiedBrowserAndSensorEvidence() throws {
        let check = fixture()
        #expect(try judge(check))
        #expect(try judge(fixture(panel: .systemOff)))
        #expect(try judge(fixture(heat: .fair)))
        #expect(try !judge(fixture(heat: .serious)))
        #expect(try !judge(fixture(heat: .critical)))
        #expect(try judge(fixture(panel: .brightnessZero)))
        #expect(check.pageURL.lastPathComponent == "benihime-\(check.session).html")
        #expect(try !judge(check, sameTab: false))
        #expect(try !judge(check, clickAt: nil))
        #expect(try !judge(check, clickAt: 0))
        #expect(try !judge(check, clickAt: 46))
        #expect(try !judge(check, frameGap: true))
    }

    @Test func incompleteOrInterruptedRunCannotPass() throws {
        #expect(try !judge(fixture(seconds: 15)))
        #expect(try !judge(fixture(skip: 20)))
        #expect(try !judge(fixture(awakeDrop: 20)))
        #expect(try !judge(fixture(screenDrop: 20)))
        #expect(try !judge(fixture(missing: 20)))
        #expect(try !judge(fixture(panelDrop: 20)))
        #expect(try !judge(fixture(panel: .normal)))
        #expect(try !judge(fixture(panel: .switching)))
    }

    @Test func waitsForReopenAndRejectsMissingRecovery() throws {
        var check = LidCheck()
        for second in 0...47 {
            let closed = second > 0 && second < 46
            let panel: PanelState = closed ? .brightnessZero : (second == 0 ? .normal : .restoreFailed)
            let time = Date(timeIntervalSince1970: Double(first) / 1000 + Double(second))
            let done = check.record(closed: closed, awake: true, screen: true, panel: panel, heat: .nominal, at: time)
            #expect(!done)
        }
        #expect(try !judge(check))
        let end = Date(timeIntervalSince1970: Double(first) / 1000 + 48)
        let done = check.record(closed: false, awake: true, screen: true, panel: .normal, heat: .nominal, at: end)
        #expect(done)
        #expect(try judge(check))
    }

    @Test func endsAfterFiveMinutesEvenWithoutSensor() {
        var check = LidCheck()
        let start = Date()
        let initial = check.record(closed: nil, awake: true, screen: true, panel: .sensorUnknown, heat: .nominal, at: start)
        let end = check.record(closed: nil, awake: true, screen: true, panel: .sensorUnknown, heat: .nominal, at: start.addingTimeInterval(300))
        #expect(!initial)
        #expect(end)
    }

    @Test func writesOnlyLastRecordingAndExpectedFields() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstFile = try fixture().save(in: directory)
        let next = fixture()
        let secondFile = try next.save(in: directory)
        #expect(firstFile == secondFile)
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: secondFile)) as? [String: Any])
        #expect(Set(json.keys) == ["format", "session", "samples"])
        #expect(json["session"] as? String == next.session)
        let rows = try #require(json["samples"] as? [[String: Any]])
        #expect(Set(rows[0].keys) == ["time", "closed", "screen", "awake", "panel", "heat"])
        #expect(rows[0]["heat"] as? String == "nominal")
        #expect(rows.count == 47)
    }
}
