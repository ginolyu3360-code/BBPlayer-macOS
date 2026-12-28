import XCTest
@testable import BBPlayerCore

final class ListeningWindowTests: XCTestCase {
    func testRollingPeriodsUniqueSongsAndUnplayedMembership() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let a = Track(bvid: "a", title: "Repeat")
        let b = Track(bvid: "b", title: "Older")
        let c = Track(bvid: "c", title: "Never")
        let d = Track(bvid: "d", title: "History only")
        try db.savePlaylist(Playlist(title: "One"), tracks: [a, b, c])
        try db.savePlaylist(Playlist(title: "Two"), tracks: [c])
        for (i, row) in [(a, 7, 30), (a, 1, 45), (b, 14, 20), (c, 0, 35), (d, 3, 50)].enumerated() {
            try db.checkpointHistory(id: "\(i)", track: row.0, started: now.addingTimeInterval(Double(-row.1) * 86400),
                                     listened: Double(row.2), completed: i == 0)
        }
        let week = try db.listeningWindow(days: 7, now: now)
        XCTAssertEqual(week.seconds, 125)
        XCTAssertEqual(week.previousSeconds, 20)
        XCTAssertEqual(week.completed, 1)
        XCTAssertEqual(week.ranking.map(\.track.id), [a.id, d.id])
        XCTAssertEqual(week.ranking.map(\.plays), [2, 1])
        XCTAssertEqual(week.overlooked.map(\.id), [c.id, b.id])
        let month = try db.listeningWindow(days: 30, now: now)
        XCTAssertEqual(month.previousSeconds, 0)
        XCTAssertEqual(month.overlooked.map(\.id), [c.id])
        XCTAssertEqual(month.seconds, 145)
    }
}
