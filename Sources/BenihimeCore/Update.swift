import CryptoKit
import Darwin
import Foundation

public struct ReleaseVersion: Comparable, CustomStringConvertible, Sendable {
    private let parts: [Int]
    public var description: String { parts.map(String.init).joined(separator: ".") }

    public init?(_ text: String) {
        let values = text.split(separator: ".", omittingEmptySubsequences: false)
        guard values.count == 3 else { return nil }
        let numbers = values.compactMap { part -> Int? in
            guard part.count <= 6, let n = Int(part), n >= 0, String(n) == part else { return nil }
            return n
        }
        guard numbers.count == 3 else { return nil }
        parts = numbers
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}

public enum UpdateError: LocalizedError {
    case key, file, signature, product, version, installer
    case unavailable, keychain, network, limit, release

    public var errorDescription: String? {
        switch self {
        case .unavailable: return "GitHub の公開リリースを取得できませんでした。時間をおいて再確認してください。ログインやトークンの登録は不要です。"
        case .keychain: return "旧版の更新用トークンを削除できませんでした。キーチェーンのロックを解除して再度お試しください。"
        case .network: return "配布先に接続できません。ネットワークを確認してもう一度お試しください。"
        case .limit: return "GitHub の利用制限に達しました。時間をおいて再試行してください。"
        case .release: return "配布情報と更新ファイルが一致しません。インストールを中止しました。"
        case .key: return "アプリ内の更新用公開鍵を読み取れません。"
        case .file: return "更新ファイルを読み取れません。ダウンロードが終わってからもう一度お試しください。"
        case .signature: return "更新ファイルの署名が一致しません。インストールを中止しました。"
        case .product: return "この更新ファイルは benihime 用ではありません。"
        case .version: return "バージョンを確認できません。"
        case .installer: return "インストーラを準備できません。"
        }
    }
}

/// The Ed25519 signature covers the product, version and complete pkg. Verify
/// it before decoding any properties or creating an executable installer.
public struct VerifiedUpdate: Sendable {
    static let maxBytes = 16 * 1024 * 1024
    public let version: ReleaseVersion
    public let package: Data

    private struct Payload: Decodable {
        let product: String
        let version: String
        let package: Data
    }

    init(data: Data, key: Data) throws {
        guard data.count > 64, data.count <= Self.maxBytes else { throw UpdateError.file }
        guard let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: key) else {
            throw UpdateError.key
        }
        let body = data.dropFirst(64)
        guard verifier.isValidSignature(data.prefix(64), for: body) else { throw UpdateError.signature }
        guard let payload = try? PropertyListDecoder().decode(Payload.self, from: Data(body)),
              payload.product == "com.github.yama36.benihime" else { throw UpdateError.product }
        guard let version = ReleaseVersion(payload.version) else { throw UpdateError.version }
        guard payload.package.starts(with: Data("xar!".utf8)) else { throw UpdateError.installer }
        self.version = version
        package = payload.package
    }

    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL, url.pathExtension == "benihimeupdate" else { throw UpdateError.file }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw UpdateError.file }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 64 && info.st_size <= maxBytes,
              let data = try file.read(upToCount: maxBytes + 1), data.count == info.st_size
        else { throw UpdateError.file }
        return data
    }

    static func publicKey(in bundle: Bundle) throws -> Data {
        guard let url = bundle.url(forResource: "UpdatePublicKey", withExtension: nil),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let key = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { throw UpdateError.key }
        return key
    }

    public init(file: URL, bundle: Bundle = .main) throws {
        try self.init(data: Self.read(file), key: Self.publicKey(in: bundle))
    }

    public func stage(after installed: ReleaseVersion, in directory: URL) throws -> URL {
        guard version > installed else { throw UpdateError.version }
        let destination = directory.appendingPathComponent("benihime-\(version)-MacBook.pkg")
        try package.write(to: destination, options: .withoutOverwriting)
        guard (try Data(contentsOf: destination)) == package else { throw UpdateError.installer }
        return destination
    }
}
