import AppKit
import CryptoKit
import SwiftUI
import Testing
@testable import BenihimeCore
@testable import benihime

@MainActor
struct UpdateViewTests {
    private final class Editor: NSTextView {
        var pasted = false
        override func paste(_ sender: Any?) { pasted = true }
    }

    @Test func tokenFieldCanPasteWithoutAMainEditMenu() throws {
        let window = UpdateWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 40),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let editor = Editor(frame: window.contentRect(forFrameRect: window.frame))
        editor.isFieldEditor = true
        editor.isEditable = true
        window.contentView = editor
        try #require(window.makeFirstResponder(editor))
        func key(_ modifiers: NSEvent.ModifierFlags, letter: String = "v") throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                         timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                         characters: letter, charactersIgnoringModifiers: letter, isARepeat: false,
                                         keyCode: letter == "v" ? 9 : 0))
        }
        _ = window.performKeyEquivalent(with: try key([]))
        _ = window.performKeyEquivalent(with: try key([.option, .command]))
        #expect(!editor.pasted)
        let handled = window.performKeyEquivalent(with: try key(.command))
        #expect(handled && editor.pasted)
        editor.string = "sample"
        _ = window.performKeyEquivalent(with: try key(.command, letter: "a"))
        #expect(editor.selectedRange() == NSRange(location: 0, length: 6))
    }

    private func signed() throws -> VerifiedUpdate {
        let signing = Curve25519.Signing.PrivateKey()
        let body = try PropertyListSerialization.data(fromPropertyList: [
            "version": "1.4.0", "product": "com.github.yama36.benihime", "package": Data("xar!test".utf8)
        ], format: .binary, options: 0)
        return try VerifiedUpdate(data: signing.signature(for: body) + body, key: signing.publicKey.rawRepresentation)
    }

    @Test func localAndRegisteredUpdatesStillRequireANewerSignedVersion() throws {
        let version = try #require(ReleaseVersion("1.4.0"))
        let older = try #require(ReleaseVersion("1.3.1"))
        let update = try signed()
        for registering in [false, true] {
            let same = UpdateScreen.result(.downloaded(update), installed: version, registering: registering)
            guard case .current(_, let saved) = same else { Issue.record("Reinstall offered"); return }
            #expect(saved == registering)
            let newer = UpdateScreen.result(.downloaded(update), installed: older, registering: registering)
            guard case .ready(let candidate) = newer else { Issue.record("No offer"); return }
            #expect(candidate.version == version)
        }
    }

    @Test func allPhasesFitTheUpdateWindow() throws {
        let screens: [(String, UpdateScreen)] = [
            ("checking", .working(.checking)), ("download", .working(.downloading)), ("verify", .working(.verifying)),
            ("settings", .connection(nil, saved: false)), ("saved", .connection(nil, saved: true)),
            ("login", .connection(UpdateError.github.localizedDescription, saved: false)),
            ("expired", .connection(UpdateError.credentials.localizedDescription, saved: true)),
            ("error", .failure(UpdateError.signature.localizedDescription)), ("opening", .opening),
            ("current", .current(try #require(ReleaseVersion("1.4.0")), registered: true)),
            ("ready", .ready(try signed()))
        ]
        for (name, screen) in screens {
            let view = UpdateContent(screen: screen, installed: "1.3.1") { _ in Issue.record("Unexpected action") }
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            let size = host.fittingSize
            #expect(size.width == 478 && size.height == 356, "Layout for \(name)")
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
