import AppKit
import XCTest
@testable import BBPlayerMac

final class PlaybackBindingTests: XCTestCase {
    @MainActor func testOverridesPersistRejectConflictsAndReset() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = try AppModel(dataRoot: root, accountDefaults: defaults)
        defer { model.shutdown() }
        model.playbackBindings.assign("1", to: .detail)
        model.playbackBindings.assign("1", to: .next)
        model.playbackBindings.assign("s", to: .shuffle)
        let restored = PlaybackBindings(defaults.dictionary(forKey: PlaybackBindings.key) as? [String: String] ?? [:])
        XCTAssertEqual(restored.keys, ["detail": "1"])
        XCTAssertEqual(restored.shortcut(.detail).modifiers, [.control, .command])
        model.playbackBindings = PlaybackBindings()
        XCTAssertEqual(defaults.dictionary(forKey: PlaybackBindings.key)?.count, 0)
        XCTAssertEqual(model.playbackBindings.shortcut(.next).key, .rightArrow)
        XCTAssertTrue(QuickAction.results("快捷键", model: model).contains { $0.title == "设置 · 自定义快捷键" })
    }
}
