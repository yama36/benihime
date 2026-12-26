import Foundation
import Testing
@testable import benihime

struct UpdateHandoffTests {
    private let home = URL(fileURLWithPath: "/Users/Example User", isDirectory: true)

    private final class App: UpdateApplication {
        var bundleIdentifier: String? = UpdateHandoff.identifier
        var bundleURL: URL?
        var executableURL: URL?
        var processIdentifier: pid_t = 23
        var accepts = true
        var requests = 0

        init(home: URL) {
            bundleURL = home.appendingPathComponent("Applications/benihime.app")
            executableURL = bundleURL?.appendingPathComponent("Contents/MacOS/benihime")
        }
        func terminate() -> Bool { requests += 1; return accepts }
    }

    private func request(_ apps: [App]) -> Bool {
        UpdateHandoff.requestQuit(applications: apps, home: home, caller: 7)
    }

    @Test func onlyRequestsNormalExitForTheInstalledApp() {
        let old = App(home: home)
        let staged = App(home: home.appendingPathComponent("staging"))
        let anotherUser = App(home: home.deletingLastPathComponent().appendingPathComponent("Other"))
        let mismatched = App(home: home)
        mismatched.bundleIdentifier = "org.example.Other"
        let differentBinary = App(home: home)
        differentBinary.executableURL = staged.executableURL
        let caller = App(home: home)
        caller.processIdentifier = 7
        let unrelated = [staged, anotherUser, mismatched, differentBinary, caller]
        #expect(request(unrelated + [old]))
        #expect(old.requests == 1)
        #expect(unrelated.allSatisfy { $0.requests == 0 })
    }

    @Test func refusesUnknownOrAmbiguousTargetsAndRespectsRefusal() {
        let first = App(home: home)
        let second = App(home: home)
        second.processIdentifier = 42
        #expect(!request([]))
        #expect(!request([first, second]))
        #expect(first.requests == 0 && second.requests == 0)
        second.bundleURL = nil
        #expect(!request([second]))
        first.accepts = false
        #expect(!request([first]))
        #expect(first.requests == 1 && second.requests == 0)
    }
}
