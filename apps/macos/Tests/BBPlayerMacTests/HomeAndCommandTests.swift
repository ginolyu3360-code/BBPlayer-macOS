import XCTest
import BBPlayerCore
@testable import BBPlayerMac

final class HomeAndCommandTests: XCTestCase {
    func testLayoutRestoresOrderAndVisibilityAndRepairsMissingSections() {
        var layout = HomeLayout()
        layout.order = [.likes, .current, .likes]
        layout.hidden.insert(.current)
        let restored = HomeLayout(data: layout.data)
        XCTAssertEqual(Array(restored.order.prefix(2)), [.likes, .current])
        XCTAssertEqual(restored.order.count, HomeSection.allCases.count)
        XCTAssertEqual(Set(restored.order), Set(HomeSection.allCases))
        XCTAssertEqual(restored.hidden, [.current])
        XCTAssertEqual(HomeLayout(data: Data()).order, HomeSection.allCases)
    }

    func testMosaicsUseEachCoverOnceAndFillSquare() {
        for count in 1...4 {
            let tiles = MosaicTile.frames(count: count, side: 151)
            XCTAssertEqual(tiles.count, count)
            XCTAssertEqual(tiles.reduce(0) { $0 + $1.width * $1.height }, 151 * 151)
            for (i, tile) in tiles.enumerated() {
                XCTAssertTrue(CGRect(x: 0, y: 0, width: 151, height: 151).contains(tile))
                for other in tiles.dropFirst(i + 1) {
                    let common = tile.intersection(other)
                    XCTAssertTrue(common.isNull || common.isEmpty)
                }
            }
        }
    }

    func testTimedTextPreservesGraphemeClustersAndBoundaries() {
        let word = LyricWord(text: "我👩‍💻们", start: 1, end: 4)
        XCTAssertEqual(TimedText(word, at: 0).upcoming, word.text)
        let parts = TimedText(word, at: 2.4)
        XCTAssertEqual(parts.sung, "我")
        XCTAssertEqual(parts.current, "👩‍💻")
        XCTAssertEqual(parts.upcoming, "们")
        XCTAssertEqual(TimedText(word, at: 4).sung, word.text)
        XCTAssertEqual(TimedText(LyricWord(text: "空", start: 1, end: 1), at: 1).sung, "空")
    }

    func testHistoryRanksPinnedFrequentAndRecentWithinMatchLevels() {
        var history = ActionHistory()
        for _ in 0..<55 { history.record("queue") }
        history.record("mute")
        history.togglePin("sleep")
        let saved = ActionHistory(data: history.data)
        XCTAssertEqual(saved.uses.count, 50)
        XCTAssertGreaterThan(saved.rank("sleep"), saved.rank("queue"))
        XCTAssertGreaterThan(saved.rank("queue"), saved.rank("mute"))
        XCTAssertEqual(saved.badge("mute"), "最近")
        XCTAssertEqual(saved.badge("queue"), "常用")
        XCTAssertEqual(ActionHistory.matchLevel("播队", title: "播放队列", aliases: ""), 3)
        XCTAssertEqual(ActionHistory.matchLevel("播放队列", title: "播放队列", aliases: ""), 0)
        XCTAssertEqual(ActionHistory.matchLevel("Qe", title: "播放队列", aliases: "queue"), 3)
        XCTAssertNil(ActionHistory.matchLevel("队播", title: "播放队列", aliases: "queue"))
    }
}
