import CryptoKit
import Foundation
import Testing
@testable import BenihimeCore

private actor ReleaseFixture: UpdateTransport {
    let info: Data
    let file: Data
    private(set) var requests = [UpdateEndpoint]()
    private(set) var phases = [UpdatePhase]()

    init(file: Data, tag: String = "benihime-v1.4.0", draft: Bool = false, prerelease: Bool = false,
         name: String = UpdateSource.filename, state: String = "uploaded",
         size: Int? = nil, id: Int = 991, count: Int = 1) throws {
        self.file = file
        let asset: [String: Any] = [
            "id": id, "name": name, "state": state, "size": size ?? file.count,
            "url": "https://example.invalid/redirect", "browser_download_url": "https://example.invalid/file"
        ]
        let json: [String: Any] = [
            "tag_name": tag, "draft": draft, "prerelease": prerelease,
            "assets": Array(repeating: asset, count: count)
        ]
        info = try JSONSerialization.data(withJSONObject: json)
    }

    func fetch(_ endpoint: UpdateEndpoint) async throws -> Data {
        requests.append(endpoint)
        if endpoint == .latest { return info }
        return file
    }

    func record(_ phase: UpdatePhase) { phases.append(phase) }
}

private struct ReleaseSample {
    let key = Curve25519.Signing.PrivateKey()
    var publicKey: Data { key.publicKey.rawRepresentation }
    let package = Data("xar!test-package".utf8)
    func sign(_ version: String = "1.4.0") throws -> Data {
        let body = try PropertyListSerialization.data(fromPropertyList: [
            "version": version, "product": "com.github.yama36.benihime", "package": package
        ], format: .binary, options: 0)
        return try key.signature(for: body) + body
    }
}

struct UpdateSourceTests {
    @Test func fetchesOnlyTheMatchingAssetIDAndVerifiesBeforeOffering() async throws {
        let sample = ReleaseSample()
        let file = try sample.sign()
        let transport = try ReleaseFixture(file: file)
        let result = try await UpdateSource.check(installed: ReleaseVersion("1.3.1"), key: sample.publicKey,
                                                  connection: transport) { await transport.record($0) }
        guard case let .downloaded(update) = result else { Issue.record("Missing download"); return }
        #expect(update.version.description == "1.4.0" && update.package == sample.package)
        #expect(await transport.requests == [.latest, .asset(id: 991, size: file.count)])
        #expect(await transport.phases == [.checking, .downloading, .verifying])
    }

    @Test(arguments: ["1.4.0", "1.4.1", "1.10.0"])
    func onlyMetadataForAnEqualOrOlderRelease(installed: String) async throws {
        let sample = ReleaseSample()
        let transport = try ReleaseFixture(file: sample.sign())
        let result = try await UpdateSource.check(installed: ReleaseVersion(installed), key: sample.publicKey,
                                                  connection: transport) { await transport.record($0) }
        guard case let .current(version) = result else { Issue.record("Unexpected download"); return }
        #expect(version.description == "1.4.0")
        #expect(await transport.requests == [.latest])
        #expect(await transport.phases == [.checking])
    }

    @Test func rejectsUnexpectedReleaseMetadataWithoutFetchingAnyBytes() async throws {
        let sample = ReleaseSample()
        let data = try sample.sign()
        let cases = try [
            ReleaseFixture(file: data, tag: "v1.4.0"), ReleaseFixture(file: data, tag: "benihime-v1.4.0-rc"),
            ReleaseFixture(file: data, tag: "benihime-v1.4.0/other"), ReleaseFixture(file: data, draft: true),
            ReleaseFixture(file: data, prerelease: true), ReleaseFixture(file: data, name: "another.benihimeupdate"),
            ReleaseFixture(file: data, state: "new"), ReleaseFixture(file: data, id: -1),
            ReleaseFixture(file: data, count: 0), ReleaseFixture(file: data, count: 2),
            ReleaseFixture(file: data, size: 0), ReleaseFixture(file: data, size: VerifiedUpdate.maxBytes + 1)
        ]
        for fixture in cases {
            await #expect(throws: UpdateError.release) {
                try await UpdateSource.check(installed: nil, key: sample.publicKey, connection: fixture)
            }
            #expect(await fixture.requests == [.latest])
        }
    }

    @Test func failsClosedOnWrongSizeWrongVersionAndCorruption() async throws {
        let sample = ReleaseSample()
        var data = try sample.sign()
        for fixture in try [ReleaseFixture(file: data, size: data.count + 1),
                            ReleaseFixture(file: data, tag: "benihime-v2.0.0")] {
            await #expect(throws: UpdateError.release) {
                try await UpdateSource.check(installed: nil, key: sample.publicKey, connection: fixture)
            }
        }
        data[75] ^= 1
        let corrupt = try ReleaseFixture(file: data)
        await #expect(throws: UpdateError.signature) {
            try await UpdateSource.check(installed: nil, key: sample.publicKey, connection: corrupt)
        }
    }

    @Test func cancellationBeforeDownloadStopsTheRequest() async throws {
        let sample = ReleaseSample()
        let transport = try ReleaseFixture(file: sample.sign())
        let operation = Task {
            try await UpdateSource.check(installed: nil, key: sample.publicKey, connection: transport) { phase in
                if phase == .downloading { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await operation.value }
        #expect(await transport.requests == [.latest])
    }
}

/// A temporary in-memory replacement. Tests never query gh or store a
/// real credential in the user's keychain.
private final class MemoryAccess: UpdateCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: UpdateToken?
    func containsToken() -> Bool { lock.withLock { stored != nil } }
    func load() -> UpdateToken? { lock.withLock { stored } }
    func save(_ token: UpdateToken) { lock.withLock { stored = token } }
    func remove() { lock.withLock { stored = nil } }
}

struct UpdateAccessTests {
    private func value(_ character: String) throws -> UpdateToken {
        try #require(UpdateToken("github_pat_" + String(repeating: character, count: 30)))
    }

    private func carries(_ token: UpdateToken?, _ expected: UpdateToken) -> Bool {
        guard let token else { return false }
        let first = GitHubHTTPS(token: token).request(.latest)
        let other = GitHubHTTPS(token: expected).request(.latest)
        return first.value(forHTTPHeaderField: "Authorization") == other.value(forHTTPHeaderField: "Authorization")
    }

    @Test func rejectsHeaderInjectionAndRedactsOutput() throws {
        for invalid in ["", "password", "github_pat_x", "github_pat_" + String(repeating: "a", count: 502),
                        "github_pat_AAAAAA\nX-Header: value", "github_pat_123456 78901"] {
            #expect(UpdateToken(invalid) == nil)
        }
        let token = try value("a")
        #expect(String(describing: token) == "<private>")
        #expect(String(reflecting: token) == "<private>")
        #expect(UpdateToken(" github_pat_" + String(repeating: "b", count: 32) + "\n") != nil)
    }

    @Test func cancellingRegistrationKeepsTheWorkingCredential() async throws {
        let store = MemoryAccess()
        let access = UpdateAccess(store: store)
        let original = try value("c")
        let candidate = try value("d")
        store.save(original)
        let sample = ReleaseSample()
        let update = try VerifiedUpdate(data: sample.sign(), key: sample.publicKey)
        let operation = Task {
            try await access.check(installed: nil, registering: candidate) { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return .downloaded(update)
            }
        }
        await #expect(throws: CancellationError.self) { try await operation.value }
        #expect(carries(store.load(), original))
    }

    @Test func registrationRequiresVerifiedBytesAndForgetRestoresCLI() async throws {
        let store = MemoryAccess()
        let access = UpdateAccess(store: store)
        let original = try value("a")
        let candidate = try value("b")
        let version = try #require(ReleaseVersion("1.4.0"))
        #expect(await access.hasToken() == false)
        store.save(original)
        #expect(await access.hasToken())
        for error in [UpdateError.credentials, .network, .signature, .release] {
            await #expect(throws: error) {
                try await access.check(installed: version, registering: candidate) { installed, supplied in
                    #expect(installed == nil && carries(supplied, candidate))
                    throw error
                }
            }
            #expect(carries(store.load(), original))
        }
        await #expect(throws: UpdateError.release) {
            try await access.check(installed: version, registering: candidate) { _, _ in .current(version) }
        }
        #expect(carries(store.load(), original))
        let sample = ReleaseSample()
        let update = try VerifiedUpdate(data: sample.sign(), key: sample.publicKey)
        _ = try await access.check(installed: version, registering: candidate) { _, _ in .downloaded(update) }
        #expect(carries(store.load(), candidate))
        _ = try await access.check(installed: version, registering: nil) { installed, supplied in
            #expect(installed == version && carries(supplied, candidate))
            return .current(version)
        }
        try access.remove()
        #expect(await access.hasToken() == false)
        _ = try await access.check(installed: version, registering: nil) { _, supplied in
            #expect(supplied == nil)
            return .current(version)
        }
    }
}
