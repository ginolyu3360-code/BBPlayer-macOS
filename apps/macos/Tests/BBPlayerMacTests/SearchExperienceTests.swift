import BBPlayerCore
import XCTest
@testable import BBPlayerMac

final class SearchExperienceTests: XCTestCase {
    func testPreviewRequiresAnActiveOnlineUnsubmittedTerm() {
        func request(_ draft: String, active: Bool = true, local: Bool = false, composing: Bool = false,
                     loadedTerm: String? = nil) -> SearchPreviewQuery? {
            SearchPreviewQuery(draft: draft, account: 42, active: active, local: local,
                               composing: composing, loadedTerm: loadedTerm)
        }
        XCTAssertEqual(request("  月光  ")?.term, "月光")
        XCTAssertEqual(request("月光")?.account, 42)
        XCTAssertNil(request("月光", active: false))
        XCTAssertNil(request("月光", local: true))
        XCTAssertNil(request("月光", composing: true))
        XCTAssertNil(request("月光", loadedTerm: "月光"))
        XCTAssertNil(request("  "))
        XCTAssertNil(request("https://b23.tv/video"))
        XCTAssertNil(request("bilibili.com"))
        XCTAssertNil(request("draft?ref=123"))
        XCTAssertNil(request("session=123"))
        XCTAssertNil(request("first\nsecond"))
    }

    func testCancelledPreviewNeverStartsLookup() async throws {
        let request = try XCTUnwrap(SearchPreviewQuery(draft: "Music", account: nil, active: true,
                                                       local: false, composing: false, loadedTerm: nil))
        let task = Task {
            try await request.results {
                XCTFail("The cancelled preview initiated a lookup for \($0)")
                return []
            }
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected preview cancellation")
        } catch is CancellationError {}
    }

    func testPreviewKeepsFirstFiveMatchesInOrder() async throws {
        let request = try XCTUnwrap(SearchPreviewQuery(draft: "Music", account: nil, active: true,
                                                       local: false, composing: false, loadedTerm: nil))
        let results = try await request.results(delay: .zero) { term in
            XCTAssertEqual(term, "Music")
            return (0..<8).map { Track(bvid: "BV\($0)", title: "Track \($0)") }
        }
        XCTAssertEqual(results.map(\.title), (0..<5).map { "Track \($0)" })
    }

    func testKeyboardSelectionWrapsAndRecoversWhenASuggestionDisappears() {
        let ids = ["history:one", "history:two", "history:three"]
        XCTAssertEqual(SearchSuggestion.nextID(in: ids, selected: nil, direction: 1), ids[0])
        XCTAssertEqual(SearchSuggestion.nextID(in: ids, selected: nil, direction: -1), ids[2])
        XCTAssertEqual(SearchSuggestion.nextID(in: ids, selected: ids[0], direction: -1), ids[2])
        XCTAssertEqual(SearchSuggestion.nextID(in: ids, selected: ids[2], direction: 1), ids[0])
        XCTAssertEqual(SearchSuggestion.nextID(in: ids, selected: "removed", direction: 1), ids[0])
        XCTAssertNil(SearchSuggestion.nextID(in: [], selected: nil, direction: 1))
    }

    func testArtistGroupingPreservesHitsAndPrioritizesArtistNameMatch() {
        let tracks = [
            Track(bvid: "1", title: "Midnight Video", artist: "Other"),
            Track(bvid: "2", title: "Second", artist: "Midnight "),
            Track(bvid: "3", title: "Third", artist: "midnight"),
            Track(bvid: "4", title: "Fourth")
        ]
        let groups = SearchArtistGroup.from(tracks, prioritizing: "midnight")
        XCTAssertEqual(groups.map(\.artist), ["Midnight", "Other"])
        XCTAssertEqual(groups[0].tracks.map(\.id), [tracks[1].id, tracks[2].id])
        XCTAssertEqual(groups[1].tracks.map(\.id), [tracks[0].id])
    }

    func testPlaylistMatchesUseLocalTitlesAndDescriptions() {
        let local = Playlist(id: "local", title: "Café", summary: "Midnight piano")
        let other = Playlist(id: "other", title: "Café Jazz")
        let remote = Playlist(id: "remote", title: "Cafe Piano", kind: "favorite")
        XCTAssertEqual(SearchPlaylistMatches.inLibrary([local, other, remote], query: "cafe piano").map(\.id), ["local"])
        XCTAssertTrue(SearchPlaylistMatches.inLibrary([local], query: " ").isEmpty)
    }

    func testResultCategoryIsRememberedSeparatelyPerQueryAndSource() {
        var categories = SearchResultCategories()
        let online = SearchResultCategories.Key(account: 42, local: false, term: "first")
        let local = SearchResultCategories.Key(account: 42, local: true, term: "first")
        let otherQuery = SearchResultCategories.Key(account: 42, local: false, term: "second")
        let otherAccount = SearchResultCategories.Key(account: 77, local: false, term: "first")
        categories[online] = .artists
        categories[local] = .playlists
        XCTAssertEqual(categories[online], .artists)
        XCTAssertEqual(categories[local], .playlists)
        XCTAssertEqual(categories[otherQuery], .videos)
        XCTAssertEqual(categories[otherAccount], .videos)
    }

    func testCategoryAnchorsSurviveTabChangesAndExpireWithOldQueries() {
        var categories = SearchResultCategories()
        let key = SearchResultCategories.Key(account: nil, local: false, term: "old")
        categories[key] = .artists
        categories[anchor: key, category: .artists] = "track:12"
        categories[anchor: key, category: .artists] = nil
        categories[key] = .playlists
        categories[anchor: key, category: .playlists] = "playlist:4"
        XCTAssertEqual(categories[anchor: key, category: .artists], "track:12")
        XCTAssertEqual(categories[anchor: key, category: .playlists], "playlist:4")

        for index in 0..<24 {
            categories[.init(account: nil, local: false, term: String(index))] = .artists
        }
        XCTAssertEqual(categories[key], .videos)
        XCTAssertNil(categories[anchor: key, category: .playlists])
    }

    @MainActor func testHeuristicBadgeBoundsScores() {
        XCTAssertEqual(SearchMatchBadge(score: .nan).score, 0)
        XCTAssertEqual(SearchMatchBadge(score: .infinity).score, 0)
        XCTAssertEqual(SearchMatchBadge(score: -0.2).score, 0)
        XCTAssertEqual(SearchMatchBadge(score: 1.2).score, 1)
        XCTAssertEqual(SearchMatchBadge(score: 0.72).score, 0.72)
    }
}
