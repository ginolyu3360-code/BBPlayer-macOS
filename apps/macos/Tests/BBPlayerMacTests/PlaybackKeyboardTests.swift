import AppKit
import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class PlaybackKeyboardTests: XCTestCase {
    @MainActor func testSpaceLeavesEditingAndNativeControlsAlone() throws {
        _ = NSApplication.shared
        func event(_ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                                            windowNumber: 0, context: nil, characters: " ",
                                            charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        }
        XCTAssertTrue(PlaybackKeys.acceptsSpace(try event(), responder: nil))
        XCTAssertFalse(PlaybackKeys.acceptsSpace(try event(), responder: NSTextView()))
        XCTAssertFalse(PlaybackKeys.acceptsSpace(try event(), responder: NSButton()))
        XCTAssertFalse(PlaybackKeys.acceptsSpace(try event(), responder: NSSlider()))
        for flags: NSEvent.ModifierFlags in [.command, .control, .option, .shift, [.command, .shift]] {
            XCTAssertFalse(PlaybackKeys.acceptsSpace(try event(flags), responder: nil))
        }
    }

    @MainActor func testOnlyPlaybackArrowCombinationsAreRoutedToEditor() throws {
        func arrow(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                                            windowNumber: 0, context: nil, characters: "\u{f700}",
                                            charactersIgnoringModifiers: "\u{f700}", isARepeat: false, keyCode: 126))
        }
        XCTAssertTrue(PlaybackKeys.isEditingArrow(try arrow([.command, .function, .numericPad])))
        XCTAssertTrue(PlaybackKeys.isEditingArrow(try arrow([.command, .option])))
        XCTAssertFalse(PlaybackKeys.isEditingArrow(try arrow([])))
        XCTAssertFalse(PlaybackKeys.isEditingArrow(try arrow([.command, .shift])))
    }

    @MainActor func testVolumeAndPlaybackModes() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        model.player.preferences.volume = 0.98
        model.adjustVolume(by: 0.05)
        XCTAssertEqual(model.player.preferences.volume, 1)
        model.adjustVolume(by: -0.05)
        XCTAssertEqual(model.player.preferences.volume, 0.95)
        model.toggleMute()
        XCTAssertEqual(model.player.preferences.volume, 0)
        model.toggleMute()
        XCTAssertEqual(model.player.preferences.volume, 0.95)
        model.player.preferences.volume = 0.01
        model.adjustVolume(by: -0.05)
        XCTAssertEqual(model.player.preferences.volume, 0)
        model.togglePlaybackShuffle()
        XCTAssertTrue(model.player.snapshot.shuffled)
        for expected: RepeatMode in [.track, .off, .queue] {
            model.cyclePlaybackRepeat()
            XCTAssertEqual(model.player.snapshot.repeatMode, expected)
        }
    }
}
