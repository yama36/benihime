import CryptoKit
import Foundation
import Testing
@testable import BenihimeCore

struct UpdateTests {
    private let key = Curve25519.Signing.PrivateKey()
    private let binary = Data("xar!sample installer".utf8)
    private var publicKey: Data { key.publicKey.rawRepresentation }

    private func signed(version: String = "1.3.0", product: String = "com.github.yama36.benihime",
                        package: Data? = nil) throws -> Data {
        let data = try PropertyListSerialization.data(fromPropertyList: [
            "product": product, "version": version, "package": package ?? binary
        ], format: .binary, options: 0)
        return try key.signature(for: data) + data
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let manager = FileManager.default
        let dir = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: dir) }
        try body(dir)
    }

    @Test func comparesNumericallyAndRejectsAmbiguousVersions() throws {
        let a = try #require(ReleaseVersion("1.9.99"))
        let b = try #require(ReleaseVersion("1.10.0"))
        let c = try #require(ReleaseVersion("2.0.0"))
        #expect(a < b && b < c && a < c)
        #expect(b.description == "1.10.0")
        for value in ["v1.3.0", "0.1", "1.03.1", "1.2.3b", "1.2.3.4", "1.-1.1",
                      "1..2", "../foo", "1.2.3\n", "1.1.1234567", "+1.2.3"] {
            #expect(ReleaseVersion(value) == nil)
        }
    }

    @Test func acceptsOnlyNewerReleaseNeverOverwritesAnotherFile() throws {
        let data = try signed()
        let update = try VerifiedUpdate(data: data, key: publicKey)
        #expect(update.package == binary)
        #expect(update.version.description == "1.3.0")
        try withDirectory { dir in
            let current = try #require(ReleaseVersion("1.3.0"))
            let later = try #require(ReleaseVersion("1.4.0"))
            let older = try #require(ReleaseVersion("1.2.1"))
            #expect(throws: UpdateError.version) { try update.stage(after: current, in: dir) }
            #expect(throws: UpdateError.version) { try update.stage(after: later, in: dir) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
            let file = try update.stage(after: older, in: dir)
            #expect(try Data(contentsOf: file) == binary)
            #expect(file.lastPathComponent == "benihime-1.3.0-MacBook.pkg")
            #expect(throws: (any Error).self) { try update.stage(after: older, in: dir) }
        }
    }

    @Test func rejectsUnsignedModifiedOrWrongKey() throws {
        let data = try signed()
        let other = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        #expect(throws: UpdateError.signature) { try VerifiedUpdate(data: data, key: other) }
        for index in [0, 64, data.count - 1] {
            var modified = data
            modified[index] ^= 1
            #expect(throws: UpdateError.signature) { try VerifiedUpdate(data: modified, key: publicKey) }
        }
        #expect(throws: UpdateError.file) { try VerifiedUpdate(data: Data(), key: publicKey) }
        #expect(throws: UpdateError.key) { try VerifiedUpdate(data: data, key: Data()) }
        #expect(throws: UpdateError.product) {
            try VerifiedUpdate(data: signed(product: "other"), key: publicKey)
        }
        #expect(throws: UpdateError.version) {
            try VerifiedUpdate(data: signed(version: "3.0.0/.."), key: publicKey)
        }
        #expect(throws: UpdateError.installer) {
            try VerifiedUpdate(data: signed(package: Data("other format".utf8)), key: publicKey)
        }
    }

    @Test func requiresRegularLocalUpdateFileWithinSizeLimit() throws {
        try withDirectory { dir in
            let source = dir.appendingPathComponent(UpdateSource.filename)
            let data = try signed()
            try data.write(to: source)
            #expect(try VerifiedUpdate.read(source) == data)
            let other = dir.appendingPathComponent("link.benihimeupdate")
            try FileManager.default.createSymbolicLink(at: other, withDestinationURL: source)
            #expect(throws: UpdateError.file) { try VerifiedUpdate.read(other) }
            let remote = try #require(URL(string: "https://example.invalid/file.benihimeupdate"))
            #expect(throws: UpdateError.file) { try VerifiedUpdate.read(remote) }
            #expect(throws: UpdateError.file) { try VerifiedUpdate.read(dir) }
            let handle = try FileHandle(forWritingTo: source)
            try handle.truncate(atOffset: UInt64(VerifiedUpdate.maxBytes + 1))
            try handle.close()
            #expect(throws: UpdateError.file) { try VerifiedUpdate.read(source) }
        }
    }
}
