import AppKit
import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class StageTests: XCTestCase {
    func testInterludeRespectsOffsetsAndDoesNotContinuePastLastLine() {
        let doc = LyricDocument(lines: [LyricLine(start: 5, end: 7, text: "First"),
                                        LyricLine(start: 14, end: 16, text: "Second")], offset: 0.5)
        XCTAssertEqual(doc.interludeSeconds(at: 0), 5)
        XCTAssertNil(doc.interludeSeconds(at: 4.5))
        XCTAssertEqual(doc.interludeSeconds(at: 6.5), 7)
        XCTAssertEqual(doc.interludeSeconds(at: 13.2), 1)
        XCTAssertNil(doc.interludeSeconds(at: 13.5))
        XCTAssertNil(doc.interludeSeconds(at: 20))
    }

    func testLiftReturnsToBaselineAtCharacterBoundaries() {
        XCTAssertEqual(TimedText.lift(progress: 0.25, count: 2), 1.6, accuracy: 0.001)
        XCTAssertEqual(TimedText.lift(progress: 0.5, count: 2), 0)
        XCTAssertEqual(TimedText.lift(progress: 1, count: 2), 0)
        XCTAssertEqual(TimedText.lift(progress: .nan, count: 0), 0)
    }

    func testSurfaceUsesHueOnlyWhenEnabled() {
        for dark in [false, true] {
            var a = PlaybackColors(hue: 0.1, dark: dark)
            var b = PlaybackColors(hue: 0.6, dark: dark)
            XCTAssertEqual(a.backdrop, b.backdrop)
            a.tinted = true
            b.tinted = true
            XCTAssertNotEqual(a.backdrop, b.backdrop)
            XCTAssertNotEqual(a.accent, b.accent)
        }
    }

    @MainActor func testFilterScopeAndHistory() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        model.section = .playlists
        let grid = try XCTUnwrap(QuickAction.results("筛选 夜 跑", model: model).first)
        guard case .filterGrid("夜 跑") = grid.target else { return XCTFail("Expected grid") }
        XCTAssertTrue(grid.transient)
        let list = Playlist(title: "Mix")
        model.openedPlaylist = list
        let action = try XCTUnwrap(QuickAction.results("FILTER  Rock  ", model: model).first)
        guard case .filterList(let id, "Rock") = action.target else { return XCTFail("Expected list") }
        XCTAssertEqual(id, list.id)
        XCTAssertTrue(action.transient)
        XCTAssertNil(QuickAction.filterTerm("筛选   "))
        model.showPlayer = true
        XCTAssertTrue(QuickAction.results("筛选 Rock", model: model).isEmpty)
    }
}
