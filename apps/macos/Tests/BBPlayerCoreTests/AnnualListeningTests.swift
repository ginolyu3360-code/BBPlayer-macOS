import XCTest
@testable import BBPlayerCore

final class AnnualListeningTests: XCTestCase {
    func testLocalYearBoundariesAndStableSongRankingAcrossSourceReplacement() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        func date(_ y: Int, _ m: Int, _ d: Int, _ hour: Int = 0) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour)))
        }
        let old = Track(bvid: "old", title: "Old title", artist: "Singer")
        let replacement = Track(bvid: "new", title: "New title", artist: "Singer")
        try db.checkpointHistory(id: "previous", track: old, started: date(2023, 12, 31, 23), listened: 100, completed: true)
        try db.checkpointHistory(id: "day1", track: old, started: date(2024, 3, 9), listened: 15, completed: false)
        let song = try XCTUnwrap(db.songIdentity(sourceID: old.id))
        try db.replaceSource(songID: song.id, with: replacement)
        try db.checkpointHistory(id: "day2", track: replacement, started: date(2024, 3, 10), listened: 20, completed: true)
        try db.checkpointHistory(id: "day3", track: replacement, started: date(2024, 3, 11), listened: 25, completed: false)
        try db.checkpointHistory(id: "next", track: replacement, started: date(2025, 1, 1), listened: 200, completed: true)

        let report = try db.annualListening(year: 2024, calendar: calendar)
        XCTAssertEqual(report.plays, 3)
        XCTAssertEqual(report.completed, 1)
        XCTAssertEqual(report.seconds, 60)
        XCTAssertEqual(report.months[2], 60)
        XCTAssertEqual(report.activeDays, 3)
        XCTAssertEqual(report.longestStreak, 3)
        XCTAssertEqual(report.trackCount, 1)
        XCTAssertEqual(report.topTracks.first?.title, "New title")
        XCTAssertEqual(report.topArtists.first?.seconds, 60)
        XCTAssertEqual(try db.annualListeningYears(now: date(2026, 1, 1), calendar: calendar), [2026, 2025, 2024, 2023])
        XCTAssertEqual(try db.annualListening(year: 2026, calendar: calendar).plays, 0)
    }
}
