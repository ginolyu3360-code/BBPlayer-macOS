import AppKit
import BBPlayerCore
import SwiftUI
import XCTest
@testable import BBPlayerMac

private struct SearchFieldHarness: View {
    let model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        MusicSearchBar(model: model, focused: $focused)
            .onChange(of: model.searchFocusRequest) { _, _ in focused = true }
            .frame(width: 520, height: 410, alignment: .topLeading)
    }
}

final class SearchKeyboardTests: XCTestCase {
    @MainActor func testKeyReleaseOutsideFieldDoesNotDismissSelection() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        let track = Track(bvid: "keyboard", title: "Keyboard test")
        try model.database.savePlaylist(Playlist(title: "Test"), tracks: [track])
        model.selectSearchSource(local: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 410),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: SearchFieldHarness(model: model))
        defer { window.orderOut(nil); window.contentView = nil }
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        model.searchFocusRequest += 1
        model.query = "Key"
        for _ in 0..<100 where model.searchSuggestions.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.searchSuggestions.first?.title, track.title)
        try await Task.sleep(for: .milliseconds(100))
        for (type, code, chars) in [(NSEvent.EventType.keyDown, 125, "\u{f701}"), (.keyUp, 125, "\u{f701}"), (.keyDown, 36, "\r")] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: window.windowNumber, context: nil,
                                                       characters: chars, charactersIgnoringModifiers: chars,
                                                       isARepeat: false, keyCode: UInt16(code)))
            NSApp.sendEvent(event)
            await Task.yield()
        }
        XCTAssertEqual(model.submittedSearch, track.title)
    }
}
