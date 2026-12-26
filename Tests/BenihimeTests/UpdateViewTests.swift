import AppKit
import CryptoKit
import SwiftUI
import Testing
@testable import BenihimeCore
@testable import benihime

@MainActor
struct UpdateViewTests {
    private func signed() throws -> VerifiedUpdate {
        let signing = Curve25519.Signing.PrivateKey()
        let body = try PropertyListSerialization.data(fromPropertyList: [
            "version": "1.5.0", "product": "com.github.yama36.benihime", "package": Data("xar!test".utf8)
        ], format: .binary, options: 0)
        return try VerifiedUpdate(data: signing.signature(for: body) + body, key: signing.publicKey.rawRepresentation)
    }

    @Test func localAndPublicUpdatesStillRequireANewerSignedVersion() throws {
        let version = try #require(ReleaseVersion("1.5.0"))
        let older = try #require(ReleaseVersion("1.4.0"))
        let update = try signed()
        for installed in [version, try #require(ReleaseVersion("1.5.1"))] {
            let same = UpdateScreen.result(.downloaded(update), installed: installed)
            guard case .current(let provided) = same else { Issue.record("Reinstall offered"); return }
            #expect(provided == version)
        }
        let newer = UpdateScreen.result(.downloaded(update), installed: older)
        guard case .ready(let candidate) = newer else { Issue.record("No offer"); return }
        #expect(candidate.version == version)
    }

    @Test func allPhasesFitTheUpdateWindow() throws {
        let screens: [(String, UpdateScreen)] = [
            ("checking", .working(.checking)), ("download", .working(.downloading)), ("verify", .working(.verifying)),
            ("unavailable", .failure(UpdateError.unavailable.localizedDescription)),
            ("error", .failure(UpdateError.signature.localizedDescription)), ("opening", .opening),
            ("current", .current(try #require(ReleaseVersion("1.4.0")))),
            ("earlier", .current(try #require(ReleaseVersion("1.3.1")))),
            ("ready", .ready(try signed()))
        ]
        for (name, screen) in screens {
            let view = UpdateContent(screen: screen, installed: "1.4.0") { _ in Issue.record("Unexpected action") }
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            let size = host.fittingSize
            #expect(size.width == 458 && size.height == 280, "Layout for \(name)")
            let container = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                                     backing: .buffered, defer: false)
            container.isReleasedWhenClosed = false
            container.contentView = host
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            #expect(rep.pixelsWide > 0 && rep.pixelsHigh > 0, "Rendering for \(name)")
            container.close()
        }
    }
}
