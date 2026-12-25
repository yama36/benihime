#!/usr/bin/swift
// Run from the repository root on the build Mac. This key authenticates
// benihime updates; it is distinct from Apple's Developer ID / notarization.
import CryptoKit
import Foundation
import Security

func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
let setup = arguments == ["--initialize"]
guard setup || arguments == ["--sign"] else { fail("Use --initialize or --sign") }
let publicFile = URL(fileURLWithPath: "resources/UpdatePublicKey")
let identity: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "com.github.yama36.benihime.update-signing",
    kSecAttrAccount as String: "release-1"
]

func signingKey() throws -> Curve25519.Signing.PrivateKey {
    var query = identity
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let data = item as? Data {
        return try Curve25519.Signing.PrivateKey(rawRepresentation: data)
    }
    guard status == errSecItemNotFound, setup,
          !FileManager.default.fileExists(atPath: publicFile.path) else {
        fail("署名鍵をキーチェーンで開けません (\(status))。配布元の Mac で実行してください。")
    }
    let key = Curve25519.Signing.PrivateKey()
    var record = identity
    record[kSecAttrLabel as String] = "benihime release signing key"
    record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    record[kSecValueData as String] = key.rawRepresentation
    let saved = SecItemAdd(record as CFDictionary, nil)
    guard saved == errSecSuccess else { fail("署名鍵をキーチェーンに保管できません (\(saved))。") }
    return key
}

do {
    let key = try signingKey()
    let publicValue = key.publicKey.rawRepresentation.base64EncodedString() + "\n"
    if setup && !FileManager.default.fileExists(atPath: publicFile.path) {
        try Data(publicValue.utf8).write(to: publicFile, options: .withoutOverwriting)
    }
    guard try String(contentsOf: publicFile, encoding: .utf8) == publicValue else {
        fail("配布元の公開鍵が一致しません。")
    }
    if setup {
        print("OK  update signing key in Keychain, public verification key ready")
        exit(0)
    }
    let info = try Data(contentsOf: URL(fileURLWithPath: "resources/Info.plist"))
    guard let values = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
          let version = values["CFBundleShortVersionString"] as? String,
          let product = values["CFBundleIdentifier"] as? String,
          product == "com.github.yama36.benihime",
          version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else {
        fail("配布対象を確認できません。")
    }
    let package = try Data(contentsOf: URL(fileURLWithPath: "dist/benihime-\(version)-MacBook.pkg"))
    guard package.starts(with: Data("xar!".utf8)), package.count < 15 * 1024 * 1024 else {
        fail("インストーラの形式またはサイズが正しくありません。")
    }
    let body = try PropertyListSerialization.data(fromPropertyList: [
        "product": product, "version": version, "package": package
    ], format: .binary, options: 0)
    let signature = try key.signature(for: body)
    guard key.publicKey.isValidSignature(signature, for: body) else { fail("署名検証に失敗しました。") }
    let output = URL(fileURLWithPath: "dist/benihime.benihimeupdate")
    try (signature + body).write(to: output, options: .atomic)
    print("OK  signed benihime \(version) update")
} catch {
    fail("更新ファイルの作成に失敗しました。署名鍵、公開鍵、配布ファイルを確認してください。")
}
