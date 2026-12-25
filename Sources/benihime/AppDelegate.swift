import AppKit
import BenihimeCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let preferences = Preferences()
    private let queue = DispatchQueue(label: "com.github.yama36.benihime.power")
    private let display = DisplaySession()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var power: PowerState = .checking
    private var lastCheck = Date.distantPast
    private var checking = false
    private var quitting = false
    private var terminatingSignal = false
    private var timer: Timer?
    private var signals: [DispatchSourceSignal] = []
    private var test: LidCheck?
    private var requested: Bool { preferences.awake && !quitting }
    private var canUseDisplay: Bool { requested && power == .on && preferences.virtualDisplay }
    private var issue: Bool {
        power.needsAttention || display.state.needsAttention || display.panelState.needsAttention
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        menuNeedsUpdate(menu)
        statusItem.menu = menu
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
        let timer = Timer(timeInterval: 1, target: self, selector: #selector(onTick(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        recheck()
    }

    @objc private func onWake(_ notification: Notification) {
        display.update(enabled: canUseDisplay, lidClosed: ClamshellStateReader.isClosed())
        updateIcon()
        recheck()
    }
    @objc private func onTick(_ timer: Timer) { tick() }

    private func tick() {
        guard !quitting else { return }
        let interval: TimeInterval = test != nil ? 2 : (power.needsAttention ? 5 : 10)
        if Date().timeIntervalSince(lastCheck) >= interval { recheck() }

        let prior = display.state
        let priorPanel = display.panelState
        let closed = ClamshellStateReader.isClosed()
        display.update(enabled: canUseDisplay, lidClosed: closed)
        if prior != display.state || priorPanel != display.panelState { updateIcon() }
        if test != nil {
            let finished = test?.record(
                closed: closed,
                awake: power == .on && Date().timeIntervalSince(lastCheck) < 5,
                screen: display.state.ready, panel: display.panelState
            )
            if finished == true { finishTest(reveal: true) }
        }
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
        lastCheck = Date()
        power = result
        display.update(enabled: canUseDisplay, lidClosed: ClamshellStateReader.isClosed())
        updateIcon()
        guard quitting else { return }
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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !quitting {
            quitting = true
            if test != nil { finishTest(reveal: false) }
            display.update(enabled: false, lidClosed: ClamshellStateReader.isClosed())
            recheck()
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        display.update(enabled: false, lidClosed: ClamshellStateReader.isClosed())
    }

    private func updateIcon() {
        let symbol: String
        if issue { symbol = "exclamationmark.triangle.fill" }
        else if power == .checking || display.state == .preparing || display.panelState == .switching { symbol = "ellipsis.circle" }
        else { symbol = power == .on ? "sun.max.fill" : "moon.zzz" }
        let info = "benihime\n\(power.description)\n\(display.state.description)\n\(display.panelState.description)"
        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: info)
        button.contentTintColor = issue ? .systemOrange : (power == .on ? .systemPink : nil)
        button.toolTip = info
        button.setAccessibilityLabel(info)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, action: Selector? = nil, symbol: String? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = action != nil && !quitting
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            menu.addItem(item)
            return item
        }
        menu.addItem(.sectionHeader(title: "benihime"))
        add(power.description, symbol: "power")
        add(display.state.description, symbol: "display.2")
        add(display.panelState.description, symbol: "laptopcomputer")
        if ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical {
            add("高温です。OFF にして冷ましてください", symbol: "thermometer.sun.fill")
        }
        menu.addItem(.separator())
        add(preferences.awake ? "スリープ防止を OFF にする" : "スリープ防止を ON にする",
            action: #selector(togglePower), symbol: preferences.awake ? "moon.zzz" : "sun.max.fill")
        let virtual = add("仮想画面を維持し、閉じたら内蔵画面を消す", action: #selector(toggleDisplay))
        virtual.state = preferences.virtualDisplay ? .on : .off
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
        preferences.awake.toggle()
        if test != nil { finishTest(reveal: true) }
        power = .checking
        display.update(enabled: false, lidClosed: ClamshellStateReader.isClosed())
        updateIcon()
        recheck()
    }

    @objc private func toggleDisplay() {
        preferences.virtualDisplay.toggle()
        if test != nil { finishTest(reveal: true) }
        display.update(enabled: canUseDisplay, lidClosed: ClamshellStateReader.isClosed())
        updateIcon()
    }

    @objc private func retry() {
        if display.state.needsAttention { display.update(enabled: false, lidClosed: ClamshellStateReader.isClosed()) }
        recheck()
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
            tick()
            openInBrowser(check.pageURL, for: check.session)
        } catch {
            reportTestFailure("テスト用の HTML を準備できませんでした。")
        }
    }

    private func cancelTest() {
        if let url = test?.pageURL { try? FileManager.default.removeItem(at: url) }
        test = nil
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
