import AppKit
import BenihimeCore
import SwiftUI
import Testing
@testable import benihime

struct WarningTests {
    private func active(_ power: PowerState = .on, display: DisplayState = .mirrored, panel: PanelState = .normal,
                        keyboard: CapsLockWarning? = nil, heat: HeatLevel = .nominal,
                        failed: Bool = false) -> [StatusWarning] {
        StatusWarning.active(heat: heat, sleepFailed: failed, power: power, panel: panel,
                             display: display, keyboard: keyboard)
    }

    @Test func everyPowerDisplayAndPanelFaultHasInstructions() {
        let states: [PowerState] = [.checking, .on, .off, .unknown, .external, .failed(enabling: true), .failed(enabling: false)]
        let screens: [DisplayState] = [.off, .preparing, .mirrored, .standalone, .extended, .unsupported,
                                       .unavailable, .notDrawing, .sizeMismatch, .mirrorFailed, .assertionFailed, .releaseFailed]
        let panels: [PanelState] = [.normal, .systemOff, .disabled, .brightnessZero, .switching,
                                   .unverified, .restoreFailed, .sensorUnknown]
        for power in states {
            #expect(active(power).map(\.id) == (power.needsAttention ? [.power] : []))
        }
        for display in screens {
            #expect(active(display: display).map(\.id) == (display.needsAttention ? [.display] : []))
        }
        for panel in panels {
            #expect(active(panel: panel).map(\.id) == (panel.needsAttention ? [.panel] : []))
        }
        #expect(active(.external).first?.instruction.contains("ほかの") == true)
        #expect(active(.failed(enabling: false)).first?.action == .recovery)
        #expect(active(display: .extended).first?.instruction.contains("外部モニター") == true)
        #expect(active(display: .sizeMismatch).first?.instruction.contains("表示サイズ") == true)
    }

    @Test func keyboardWarningsAreSpecificAndDoNotRequestOptionalMonitoring() throws {
        for fault in CapsLockWarning.allCases {
            let warning = try #require(active(keyboard: fault).first)
            #expect(warning.id == .keyboard && warning.title == fault.rawValue)
            #expect(!warning.instruction.contains("入力監視"))
            #expect((warning.action == .accessibility) == (fault == .accessibility || fault == .filter))
        }
        #expect(active(keyboard: .lamp).first?.instruction.contains("ON／OFF") == true)
        #expect(active(keyboard: .accessibility).first?.instruction.contains("停止中") == true)
    }

    @Test(arguments: KeyboardSettingsPane.allCases)
    func settingsRequestHasADirectRouteAndManualFallback(pane: KeyboardSettingsPane) {
        let expected: (String, String) = switch pane {
        case .accessibility: ("com.apple.preference.security?Privacy_Accessibility", "アクセシビリティ")
        case .inputMonitoring: ("com.apple.preference.security?Privacy_ListenEvent", "入力監視")
        case .keyboard: ("com.apple.Keyboard-Settings.extension", "キーボード")
        }
        for success in [true, false] {
            var pages = [URL]()
            var failures = [String]()
            pane.open(using: { pages.append($0); return success }, onFailure: { failures.append($0) })
            #expect(pages.map(\.absoluteString) == ["x-apple.systempreferences:" + expected.0])
            #expect(failures.count == (success ? 0 : 1))
            if !success {
                #expect(failures.first?.contains("システム設定") == true)
                #expect(failures.first?.contains(expected.1) == true)
            }
        }
    }

    @MainActor @Test func recheckReturnsFeedbackEvenWhenTheWarningIsUnchanged() {
        let warning = active(keyboard: .accessibility)
        func summary(_ warnings: [StatusWarning], checking: Bool = false, at date: Date? = nil) -> String {
            WarningView(warnings: warnings, checking: checking, lastManualCheck: date,
                        recheck: {}, perform: { _ in }, close: {}).summary
        }
        let first = Date(timeIntervalSince1970: 1_700_000_000)
        let result = summary(warning, at: first)
        #expect(result.contains("警告が 1 件残っています"))
        #expect(result != summary(warning))
        #expect(result != summary(warning, at: first.addingTimeInterval(1)))
        #expect(summary(warning, checking: true, at: first).contains("確認しています"))
        #expect(summary([], checking: true, at: first).contains("確認しています"))
        #expect(summary([], at: first).contains("警告はありません"))
    }

    @Test func highTemperatureAndFailureToSleepComeFirstAndResolveIndependently() {
        #expect(active(heat: .fair).isEmpty)
        #expect(active(.off, display: .off).isEmpty)
        for heat in [HeatLevel.serious, .critical] {
            let all = active(.failed(enabling: false), display: .mirrorFailed, panel: .restoreFailed,
                             keyboard: .accessibility, heat: heat, failed: true)
            #expect(all.map(\.id) == [.heat, .sleep, .power, .panel, .display, .keyboard])
            #expect(all.allSatisfy { !$0.title.isEmpty && !$0.instruction.isEmpty })
            #expect(all[0].instruction.contains("冷まし") && all[1].instruction.contains("Apple メニュー"))
        }
        #expect(active(keyboard: .accessibility, failed: true).map(\.id) == [.sleep, .keyboard])
        #expect(active(failed: true).map(\.id) == [.sleep])
        #expect(active().isEmpty)
    }

    @MainActor @Test func warningWindowFitsForOneManyAndResolvedWarnings() throws {
        let examples = [
            ("access", active(keyboard: .accessibility)), ("external", active(display: .extended)),
            ("multiple", active(.external, display: .mirrorFailed, panel: .restoreFailed,
                                 keyboard: .lamp, heat: .serious, failed: true)),
            ("checking", active()), ("resolved", active())
        ]
        for (name, warnings) in examples {
            let view = WarningView(warnings: warnings, checking: name == "checking", lastManualCheck: Date(),
                                   recheck: { Issue.record("Unexpected recheck") },
                                   perform: { _ in Issue.record("Unexpected action") }, close: {})
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            let size = host.fittingSize
            #expect(size.width == 478 && size.height >= 125 && size.height < 510, "Layout for \(name)")
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            #expect(rep.pixelsWide > 0 && rep.pixelsHigh > 0)
            window.close()
        }
    }
}
