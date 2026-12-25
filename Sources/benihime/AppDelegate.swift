import AppKit
import BenihimeCore
import IOKit.pwr_mgt
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let preferences: Preferences
    private let queue = DispatchQueue(label: "com.github.yama36.benihime.power")
    private let display = DisplaySession()
    private lazy var statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var power: PowerState = .checking
    private var lastCheck: TimeInterval = -.infinity
    private var lastAudit: TimeInterval = -.infinity
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var heat: HeatLevel { HeatLevel(ProcessInfo.processInfo.thermalState) }
    private lazy var policy = EnergyPolicy(settings: preferences.autoOff)
    private var monitor: PowerMonitor?
    private var heatObserver: NSObjectProtocol?
    private var pendingSleep: SleepRequest?
    private var sleepFailed = false
    private var settingsWindow: NSWindow?
    private var checking = false
    private var quitting = false
    private var terminatingSignal = false
    private var timer: Timer?
    private var signals: [DispatchSourceSignal] = []
    private var test: LidCheck?
    private var requested: Bool { preferences.awake && !quitting }
    private var canUseDisplay: Bool { requested && power == .on && preferences.virtualDisplay }
    private var issue: Bool {
        power.needsAttention || display.state.needsAttention || display.panelState.needsAttention ||
            sleepFailed || heat == .serious || heat == .critical
    }

    init(preferences: Preferences = Preferences()) {
        self.preferences = preferences
        super.init()
    }

    func makeMenu(for button: NSButton?) -> NSMenu {
        // Keep the same short name beside the changing sun, moon or warning.
        // The MacBook menu bar has limited room next to the camera housing.
        button?.title = "紅"
        button?.imagePosition = .imageLeading
        button?.font = .menuBarFont(ofSize: 0)
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        menuNeedsUpdate(menu)
        return menu
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem.menu = makeMenu(for: statusItem.button)
        updateIcon()

        for code in [SIGTERM, SIGINT] {
            signal(code, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: code, queue: .main)
            source.setEventHandler { [weak self] in
                self?.terminatingSignal = true
                NSApp.terminate(nil)
            }
            signals.append(source)
            source.resume()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(onWake(_:)), name: NSWorkspace.didWakeNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(onSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil
        )
        heatObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        monitor = PowerMonitor { [weak self] in
            guard let self, self.requested || self.pendingSleep != nil || self.display.panelState.needsAttention else { return }
            self.refresh()
        }
        refresh(forceAudit: true)
    }

    @objc private func onSleep(_ notification: Notification) {
        pendingSleep = nil
        sleepFailed = false
    }

    @objc private func onWake(_ notification: Notification) {
        pendingSleep = nil
        policy = EnergyPolicy(settings: preferences.autoOff)
        refresh(forceAudit: true)
    }

    @objc private func onTick(_ timer: Timer) { refresh(record: true) }

    private func scheduleTimer() {
        let interval = Monitoring.interval(
            enabled: requested, observingLid: monitor?.observesLid == true,
            testing: test != nil,
            transitioning: pendingSleep != nil || display.state == .preparing || display.panelState == .switching,
            risk: requested && policy.watchingWarmInterval,
            retry: power.needsAttention || display.state.needsAttention || display.panelState.needsAttention
        )
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        timer = nil
        guard let interval, !quitting else { return }
        let next = Timer(timeInterval: interval, target: self, selector: #selector(onTick(_:)), userInfo: nil, repeats: true)
        next.tolerance = min(interval * 0.15, 0.5)
        next.fireDate = Date().addingTimeInterval(interval)
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func refresh(record: Bool = false, forceAudit: Bool = false) {
        guard !quitting else { return }
        let instant = now
        let closed = ClamshellStateReader.isClosed()
        let currentHeat = heat
        if requested && policy.settings.enabled {
            let battery = policy.settings.batteryPercent == nil ? nil : BatteryState.current()
            if let reason = policy.evaluate(heat: currentHeat, battery: battery, closed: closed, now: instant) {
                stop(for: reason, closed: closed)
                return
            }
        }
        let check: Monitoring.Check = forceAudit ? .full : Monitoring.check(
            power: power, testing: test != nil, sinceCheck: instant - lastCheck, sinceAudit: instant - lastAudit
        )
        switch check {
        case .none: break
        case .registry:
            if SleepStateReader.registryConfirmsAwake() { lastCheck = instant } else { recheck() }
        case .full: recheck()
        }

        display.update(enabled: canUseDisplay, lidClosed: closed)
        if record, test != nil {
            let finished = test?.record(
                closed: closed, awake: power == .on && instant - lastCheck < 5,
                screen: display.state.ready, panel: display.panelState, heat: currentHeat
            )
            if finished == true { finishTest(reveal: true) }
        }
        resolveSleep(closed: closed)
        updateIcon()
        scheduleTimer()
    }

    private func stop(for reason: StopReason, closed: Bool?) {
        // Persist OFF before releasing anything so a relaunch cannot re-arm it.
        preferences.stop(for: reason)
        if test != nil { finishTest(reveal: false) }
        policy = EnergyPolicy(settings: preferences.autoOff)
        let manual = reason == .transport
        pendingSleep = manual || closed == true ? SleepRequest(manual: manual, now: now) : nil
        sleepFailed = false
        power = .checking
        display.update(enabled: false, lidClosed: closed)
        updateIcon()
        scheduleTimer()
        recheck()
    }

    private func resolveSleep(closed: Bool?) {
        guard let pending = pendingSleep else { return }
        let action = pending.action(
            power: power, display: display.state, panel: display.panelState, closed: closed, now: now
        )
        guard action != .wait else { return }
        pendingSleep = nil
        guard action != .cancel else { return }
        // One request as the console user. No new privileged commands.
        sleepFailed = action == .blocked || !Self.requestSystemSleep()
        if sleepFailed && pending.manual {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "スリープを要求できませんでした"
            alert.informativeText = "カバンに入れず、メニューで OFF を確認し、Apple メニューからスリープを選んでください。"
            alert.runModal()
        }
    }

    private static func requestSystemSleep() -> Bool {
        let connection = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard connection != 0 else { return false }
        defer { IOServiceClose(connection) }
        return IOPMSleepSystem(connection) == kIOReturnSuccess
    }

    // Slow sudo and pmset operations never block the menu. If intent changed
    // while a request ran, apply the latest intent before publishing the result.
    private func recheck() {
        guard !checking else { return }
        checking = true
        let enabled = requested
        queue.async { [weak self] in
            let result = PowerSession().reconcile(enabled: enabled)
            DispatchQueue.main.async { self?.completed(result, requested: enabled) }
        }
    }

    private func completed(_ result: PowerState, requested target: Bool) {
        checking = false
        guard target == requested else { recheck(); return }
        lastCheck = now
        lastAudit = lastCheck
        power = result
        guard quitting else { refresh(); return }
        if result == .failed(enabling: false) && !terminatingSignal {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "スリープを復旧できませんでした"
            alert.informativeText = "再試行を続けるか、終了後にターミナルで sudo pmset -a disablesleep 0 を実行してください。"
            alert.addButton(withTitle: "復旧を再試行")
            alert.addButton(withTitle: "このまま終了")
            if alert.runModal() == .alertFirstButtonReturn {
                preferences.awake = false
                quitting = false
                NSApp.reply(toApplicationShouldTerminate: false)
                recheck()
                return
            }
        }
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !quitting else { return false }
        sender.activate()
        if let window = settingsWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
        } else {
            // This also works if macOS has hidden the status item for lack of space.
            statusItem.menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !quitting {
            quitting = true
            pendingSleep = nil
            if test != nil { finishTest(reveal: false) }
            display.update(enabled: false, lidClosed: ClamshellStateReader.isClosed())
            recheck()
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        if let heatObserver { NotificationCenter.default.removeObserver(heatObserver) }
        monitor = nil
        display.update(enabled: false, lidClosed: ClamshellStateReader.isClosed())
    }

    private func updateIcon() {
        let symbol: String
        if issue { symbol = "exclamationmark.triangle.fill" }
        else if power == .checking || display.state == .preparing || display.panelState == .switching { symbol = "ellipsis.circle" }
        else { symbol = power == .on ? "sun.max.fill" : "moon.zzz" }
        let info = "benihime\n\(power.description)\n\(display.state.description)\n\(display.panelState.description)"
        guard let button = statusItem.button else { return }
        let extra = [preferences.stopReason?.description, sleepFailed ? "スリープ要求に失敗" : nil,
                     "熱状態　\(heat.description)"].compactMap { $0 }.joined(separator: "\n")
        let label = info + "\n" + extra
        guard button.toolTip != label else { return }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.contentTintColor = issue ? .systemOrange : (power == .on ? .systemPink : nil)
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, action: Selector? = nil, symbol: String? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = action != nil && !quitting && pendingSleep == nil
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(item)
            return item
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        menu.addItem(.sectionHeader(title: "benihime  " + version))
        add(power.description, symbol: "power")
        if let reason = preferences.stopReason { add(reason.description, symbol: "pause.circle") }
        if sleepFailed { add("スリープ要求に失敗 · 復旧手順を確認", symbol: "exclamationmark.triangle") }
        let video = display.virtualMode.map { " · " + $0 } ?? ""
        add(display.state.description + video, symbol: "display.2")
        add(display.panelState.description, symbol: "laptopcomputer")
        let charge = BatteryState.current()?.description ?? "残量不明"
        add("熱状態　\(heat.description) · \(charge)", symbol: "thermometer.medium")
        if policy.watchingWarmInterval {
            add("熱状態を監視中 · \(policy.settings.warmSeconds) 秒続くと OFF", symbol: "timer")
        }
        if heat == .serious || heat == .critical {
            add("高温です。通気のよい場所で冷ましてください", symbol: "thermometer.sun.fill")
        }
        menu.addItem(.separator())
        add(preferences.awake ? "スリープ防止を OFF にする" : "スリープ防止を ON にする",
            action: #selector(togglePower), symbol: preferences.awake ? "moon.zzz" : "sun.max.fill")
        let virtual = add("仮想画面を維持し、閉じたら内蔵画面を消す", action: #selector(toggleDisplay))
        virtual.state = preferences.virtualDisplay ? .on : .off
        add("自動 OFF の設定…　\(policy.settings.enabled ? "有効" : "無効")",
            action: #selector(showSettings), symbol: "slider.horizontal.3").keyEquivalent = ","
        add("持ち運び前にスリープ…", action: #selector(prepareForTravel), symbol: "bag")
        if issue { add("状態を再確認", action: #selector(retry), symbol: "arrow.clockwise") }
        menu.addItem(.separator())
        let check = add(test == nil ? "蓋を閉じるテストを開始…" : "テストを終了して記録を表示",
                        action: #selector(toggleTest), symbol: "checkmark.rectangle")
        check.isEnabled = !quitting && (test != nil || (canUseDisplay && display.state.ready))
        add("使い方と復旧手順", action: #selector(showGuide), symbol: "questionmark.circle")
        menu.addItem(.separator())
        add("スリープを戻して終了", action: #selector(quit), symbol: "power").keyEquivalent = "q"
    }

    @objc private func togglePower() {
        pendingSleep = nil
        sleepFailed = false
        preferences.awake.toggle()
        policy = EnergyPolicy(settings: preferences.autoOff)
        if test != nil { finishTest(reveal: true) }
        power = .checking
        refresh(forceAudit: true)
    }

    @objc private func toggleDisplay() {
        preferences.virtualDisplay.toggle()
        if test != nil { finishTest(reveal: true) }
        refresh()
    }

    @objc private func showSettings() {
        if let window = settingsWindow, window.isVisible {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let view = AutoOffView(settings: policy.settings) { [weak self] value in
            guard let self else { return }
            self.settingsWindow?.close()
            self.settingsWindow = nil
            guard let value, value != self.policy.settings else { return }
            self.preferences.autoOff = value
            self.policy = EnergyPolicy(settings: value)
            self.refresh()
        }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: host)
        window.title = "benihime　自動 OFF の設定"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.setContentSize(host.view.fittingSize)
        window.center()
        settingsWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func prepareForTravel() {
        let alert = NSAlert()
        alert.messageText = "持ち運びの前に Air をスリープしますか？"
        alert.informativeText = "Air 上の画面操作は中断されます。作業を保存してから実行し、スリープを確認してからカバンに入れてください。スリープ防止は手動で再開するまで OFF になります。"
        alert.addButton(withTitle: "スリープする")
        alert.addButton(withTitle: "キャンセル").keyEquivalent = "\u{1b}"
        if alert.runModal() == .alertFirstButtonReturn {
            stop(for: .transport, closed: ClamshellStateReader.isClosed())
        }
    }

    @objc private func retry() {
        if display.state.needsAttention { display.update(enabled: false, lidClosed: ClamshellStateReader.isClosed()) }
        refresh(forceAudit: true)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func showGuide() {
        guard let page = Bundle.main.url(forResource: "index", withExtension: "html") else { return }
        openInBrowser(page)
    }

    private func openInBrowser(_ page: URL, for sessionID: String? = nil) {
        // Use the default web browser even if a text editor owns .html files.
        // The HTTPS URL is only used to look up the application.
        let workspace = NSWorkspace.shared
        guard let browser = workspace.urlForApplication(toOpen: URL(string: "https://example.invalid/")!) else {
            if sessionID != nil { cancelTest() }
            reportTestFailure("既定のブラウザが見つかりません。")
            return
        }
        workspace.open([page], withApplicationAt: browser, configuration: .init()) { [weak self] _, error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                if let sessionID, self.test?.session == sessionID { self.cancelTest() }
                self.reportTestFailure("ガイドの HTML を開けませんでした。")
            }
        }
    }

    @objc private func toggleTest() {
        if test != nil { finishTest(reveal: true); return }
        guard canUseDisplay && display.state.ready,
              let source = Bundle.main.url(forResource: "index", withExtension: "html") else { return }
        let check = LidCheck()
        do {
            // Launch Services does not have to preserve a fragment on a file
            // URL. Pair the tab with the recording by a unique filename.
            try FileManager.default.copyItem(at: source, to: check.pageURL)
            test = check
            refresh(record: true)
            guard test?.session == check.session else { return }
            openInBrowser(check.pageURL, for: check.session)
        } catch {
            reportTestFailure("テスト用の HTML を準備できませんでした。")
        }
    }

    private func cancelTest() {
        if let url = test?.pageURL { try? FileManager.default.removeItem(at: url) }
        test = nil
        scheduleTimer()
    }

    private func finishTest(reveal: Bool) {
        guard let recording = test else { return }
        cancelTest()
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/benihime", isDirectory: true)
        do {
            let url = try recording.save(in: base)
            if reveal { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } catch {
            if reveal { reportTestFailure("lid-check.json を保存できませんでした。") }
        }
    }

    private func reportTestFailure(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }
}
