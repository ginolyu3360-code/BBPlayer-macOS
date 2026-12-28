import XCTest
import BBPlayerCore
@testable import BBPlayerMac

final class MotionTests: XCTestCase {
    func testMotionBoundsAndAccessibility() {
        for style in BackdropMotion.allCases {
            for phase in stride(from: 0.0, through: 12.0, by: 0.2) {
                for layer in 0...2 {
                    let center = style.center(at: phase, layer: layer)
                    XCTAssertTrue((0...1).contains(center.x))
                    XCTAssertTrue((0...1).contains(center.y))
                }
            }
        }
        for style in LyricMotion.allCases { XCTAssertEqual(style.duration(reduced: true), 0) }
        XCTAssertEqual(LyricMotion.instant.duration(reduced: false), 0)
        XCTAssertGreaterThan(LyricMotion.glide.duration(reduced: false), LyricMotion.standard.duration(reduced: false))
    }

    func testListeningRulesCombineConditionsBeforeLimitingAndReload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("db"))
        let now = Date()
        for (index, name) in ["Other", "Live 10", "Live 2", "Live 1"].enumerated() {
            let track = Track(bvid: "test\(index)", title: name, artist: "Group")
            for play in 0..<(index == 3 ? 1 : 2) {
                try db.checkpointHistory(id: "\(index)-\(play)", track: track,
                                         started: now.addingTimeInterval(-120), listened: 45, completed: false)
            }
        }
        var rule = ListeningRule(name: "Live", days: 7, keyword: "group LIVE", minimumPlays: 2,
                                 minimumSeconds: 90, order: .title, limit: 1)
        try db.saveState([rule], key: ListeningRule.storageKey)
        XCTAssertEqual(try db.state([ListeningRule].self, key: ListeningRule.storageKey), [rule])
        let stats = try db.listeningWindow(days: rule.days, now: now)
        XCTAssertEqual(rule.entries(in: stats).map(\.track.title), ["Live 2"])
        rule.limit = 0
        XCTAssertEqual(rule.entries(in: stats).map(\.track.title), ["Live 2", "Live 10"])
        rule.minimumSeconds = 91
        XCTAssertTrue(rule.entries(in: stats).isEmpty)
    }
}
