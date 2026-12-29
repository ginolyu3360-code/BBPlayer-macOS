import XCTest
import BBPlayerCore
@testable import BBPlayerMac

final class StudioTests: XCTestCase {
    func testPracticeBoundariesAndBookmarkOrder() {
        XCTAssertNil(TrackPractice.range(start: 3, end: 3.1, duration: 10))
        XCTAssertNil(TrackPractice.range(start: 3, end: 11, duration: 10))
        XCTAssertEqual(TrackPractice.range(start: 3, end: 6, duration: 10), 3..<6)
        var practice = TrackPractice()
        for time in [10.0, 2, 2.25, -1, .nan] { practice.mark(time) }
        XCTAssertEqual(practice.bookmarks, [2, 10])
    }

    @MainActor func testTrackPracticePersistsIndependently() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        var state = PlaybackSnapshot()
        state.queue = [Track(bvid: "one", title: "A"), Track(bvid: "two", title: "B")]
        try db.saveState(state, key: "playback")
        let model = try AppModel(dataRoot: root)
        defer { model.shutdown() }
        var practice = TrackPractice()
        practice.volume = 0.65
        practice.mark(9)
        model.player.updatePractice(practice)
        XCTAssertEqual(try db.state(TrackPractice.self, key: "practice-" + state.queue[0].id), practice)
        XCTAssertNil(try db.state(TrackPractice.self, key: "practice-" + state.queue[1].id))
    }

    func testCombinationRequiresEveryStepToBeValid() {
        XCTAssertEqual(CommandRecipe.parse("倍速 1.5；定时 20;跳转 0:08", duration: 100), [.rate(1.5), .sleep(20), .seek(8)])
        for bad in ["音量 30;倍速 4", "音量 20;跳转 1:59", "倍速 1;", "定时 0;定时 0;定时 0;定时 0;定时 0"] {
            XCTAssertNil(CommandRecipe.parse(bad, duration: 90))
        }
    }

    func testLocalReviewDoesNotDiscardAlternateVersions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tracks = try [10, 11, 15, 16].map { seconds in
            var song = Track(bvid: String(seconds), title: "Test", artist: "Name", duration: Double(seconds), source: "local")
            let url = root.appendingPathComponent(String(seconds) + ".wav")
            song.localFileURL = url
            if seconds != 16 { try Data([1]).write(to: url) }
            return song
        }
        let result = LocalReview(tracks)
        XCTAssertEqual(result.retained, [tracks[0], tracks[2]])
        XCTAssertEqual(result.missing, [tracks[3]])
        XCTAssertEqual(result.similar, Array(tracks.prefix(2)))
    }
}
