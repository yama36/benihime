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

    @Test(arguments: [UpdatePhase.checking, .downloading, .verifying])
    func cancellationStopsAtEachStage(when stop: UpdatePhase) async throws {
        let sample = ReleaseSample()
        let file = try sample.sign()
        let transport = try ReleaseFixture(file: file)
        let operation = Task {
            try await UpdateSource.check(installed: nil, key: sample.publicKey, connection: transport) { phase in
                if phase == stop { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await operation.value }
        switch stop {
        case .checking: #expect(await transport.requests.isEmpty)
        case .downloading: #expect(await transport.requests == [.latest])
        case .verifying: #expect(await transport.requests == [.latest, .asset(id: 991, size: file.count)])
        }
    }

    @Test func diagnosticFetchesAndVerifiesTheSignedPublicRelease() async throws {
        let sample = ReleaseSample()
        let file = try sample.sign("1.5.0")
        let transport = try ReleaseFixture(file: file, tag: "benihime-v1.5.0")
        let result = try await UpdateSource.check(installed: nil, key: sample.publicKey, connection: transport)
        guard case let .downloaded(verified) = result else { Issue.record("Missing signed file"); return }
        #expect(verified.package == sample.package && verified.version.description == "1.5.0")
        #expect(await transport.requests == [.latest, .asset(id: 991, size: file.count)])
    }
}
