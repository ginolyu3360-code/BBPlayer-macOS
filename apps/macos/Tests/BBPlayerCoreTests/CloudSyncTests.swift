import GRDB
import XCTest
@testable import BBPlayerCore

final class CloudSyncTests: XCTestCase {
    private let actor = "00000000-0000-0000-0000-000000000001"
    private let remote = "00000000-0000-0000-0000-000000000002"
    private let realm = "00000000-0000-0000-0000-000000000099"

    func testInvalidProfile() throws {
        for endpoint in ["http://example.invalid", "https://example.invalid/path", "https://user@example.invalid", "https://example.invalid/?secret=x"] {
            XCTAssertThrowsError(try CloudSyncProfile(endpoint: endpoint, serverID: realm, actor: actor, token: String(repeating: "a", count: 43)))
        }
        XCTAssertThrowsError(try CloudSyncProfile(endpoint: "https://example.invalid", serverID: realm, actor: actor, token: String(repeating: "a", count: 43) + "\n"))
    }

    @MainActor func testExchangeRetainsOutboxAndAcknowledgesOnlyAfterDurableReceipt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let engine = try SyncEngine(library: db, actor: actor)
        let entity = "playlist:00000000-0000-0000-0000-000000000021"
        let local = try engine.record(entity: entity, field: "title", value: SyncValue(text: "Original"))
        let incoming = SyncOperation(actor: remote, sequence: 1, context: [actor: 1], entity: entity, field: "title", value: SyncValue(text: "New"))
        let profile = try CloudSyncProfile(endpoint: "https://example.invalid", serverID: realm, actor: actor, token: String(repeating: "a", count: 43))
        let session = try CloudSyncSession(profile: profile, engine: engine)
        do {
            _ = try await session.step { _, _ in throw CloudSyncError.rejected(503) }
            XCTFail("Expected failed transport")
        } catch { }
        XCTAssertEqual(try engine.outbox(peer: "cloud:" + realm).map(\.id), [local.id])
        do {
            _ = try await session.step { _, _ in LANSyncResponse(deviceID: realm, actor: remote, operations: [incoming], acknowledged: [local.id], remaining: false) }
            XCTFail("Expected invalid realm")
        } catch { }
        XCTAssertEqual(try engine.outbox(peer: "cloud:" + realm).map(\.id), [local.id])
        for invalidACK in [[], [local.id, local.id]] {
            do {
                _ = try await session.step { _, _ in LANSyncResponse(deviceID: realm, actor: realm, operations: [incoming], acknowledged: invalidACK, remaining: false) }
                XCTFail("Expected invalid upload acknowledgement")
            } catch CloudSyncError.invalidResponse {}
            XCTAssertEqual(try engine.outbox(peer: "cloud:" + realm).map(\.id), [local.id])
            XCTAssertEqual(try db.playlists().first?.title, "Original")
        }
        let more = try await session.step { _, request in
            XCTAssertEqual(request.serverID, self.realm)
            XCTAssertEqual(request.revision, [self.actor: 1])
            XCTAssertTrue(request.confirmed.isEmpty)
            XCTAssertEqual(request.operations.map(\.id), [local.id])
            return LANSyncResponse(deviceID: self.realm, actor: self.realm, operations: [incoming], acknowledged: [local.id], remaining: false)
        }
        XCTAssertTrue(more)
        XCTAssertEqual(try db.playlists().first?.title, "New")
        let done = try await session.step { _, request in
            XCTAssertEqual(request.acknowledged, [incoming.id])
            XCTAssertEqual(Set(request.confirmed), Set([local.id, incoming.id]))
            return LANSyncResponse(deviceID: self.realm, actor: self.realm, operations: [], acknowledged: request.operations.map(\.id), remaining: false)
        }
        XCTAssertFalse(done)
    }
    @MainActor func testCloudPageRollsBackPartialApplicationAndUploadAck() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let engine = try SyncEngine(library: db, actor: actor)
        let entity = "playlist:00000000-0000-0000-0000-000000000021"
        let local = try engine.record(entity: entity, field: "title", value: SyncValue(text: "Original"))
        let first = SyncOperation(actor: remote, sequence: 1, context: [actor: 1], entity: entity, field: "title", value: SyncValue(text: "First"))
        let blocked = SyncOperation(actor: remote, sequence: 2, context: [remote: 1, actor: 2], entity: entity, field: "title", value: SyncValue(text: "Blocked"))
        let peer = "cloud:" + realm
        XCTAssertThrowsError(try engine.receiveCloudPage([first, blocked], peer: peer, uploaded: [local.id])) { error in
            guard let cloudError = error as? CloudSyncError else { return XCTFail("Unexpected error: \(error)") }
            guard case .missingDependencies = cloudError else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertEqual(try db.playlists().first?.title, "Original")
        XCTAssertEqual(try engine.revision()[remote] ?? 0, 0)
        XCTAssertEqual(try engine.outbox(peer: peer).map(\.id), [local.id])
        XCTAssertTrue(try engine.cloudSnapshot(peer: peer).confirmed.isEmpty)
        // An unapplied orphan would not be visible in revision or outbox.
        XCTAssertEqual(try db.pool.read { try String.fetchAll($0, sql: "SELECT id FROM sync_operation ORDER BY id") }, [local.id])
        XCTAssertEqual(try db.pool.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM sync_ack WHERE peer=?", arguments: [peer]) }, 0)

    }
    @MainActor func testCloudPageRejectsFutureLocalActorAfterRollback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let engine = try SyncEngine(library: db, actor: actor)
        let entity = "playlist:00000000-0000-0000-0000-000000000021"
        let local = try engine.record(entity: entity, field: "title", value: SyncValue(text: "Original"))
        let future = SyncOperation(actor: actor, sequence: 2, context: [actor: 1], entity: entity, field: "title", value: SyncValue(text: "Future"))
        let peer = "cloud:" + realm
        XCTAssertThrowsError(try engine.receiveCloudPage([future], peer: peer, uploaded: [local.id])) { error in
            guard let cloudError = error as? CloudSyncError else { return XCTFail("Unexpected error: \(error)") }
            guard case .invalidResponse = cloudError else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertEqual(try db.playlists().first?.title, "Original")
        XCTAssertEqual(try engine.revision()[actor], 1)
        XCTAssertEqual(try engine.outbox(peer: peer).map(\.id), [local.id])
        XCTAssertTrue(try engine.cloudSnapshot(peer: peer).confirmed.isEmpty)

    }

    @MainActor func testConfirmedWitnessSurvivesServerRejection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let engine = try SyncEngine(library: db, actor: actor)
        let entity = "playlist:00000000-0000-0000-0000-000000000021"
        let first = try engine.record(entity: entity, field: "title", value: SyncValue(text: "First"))
        let peer = "cloud:" + realm
        let profile = try CloudSyncProfile(endpoint: "https://example.invalid", serverID: realm, actor: actor, token: String(repeating: "a", count: 43))
        let session = try CloudSyncSession(profile: profile, engine: engine)
        _ = try await session.step { _, request in
            XCTAssertTrue(request.confirmed.isEmpty)
            XCTAssertEqual(request.operations.map(\.id), [first.id])
            return LANSyncResponse(deviceID: self.realm, actor: self.realm, operations: [], acknowledged: [first.id], remaining: false)
        }
        XCTAssertEqual(try engine.cloudSnapshot(peer: peer).confirmed, [first.id])
        let second = try engine.record(entity: entity, field: "title", value: SyncValue(text: "Second"))
        do {
            _ = try await session.step { _, request in
                XCTAssertEqual(request.confirmed, [first.id])
                XCTAssertEqual(request.operations.map(\.id), [second.id])
                throw CloudSyncError.rejected(409)
            }
            XCTFail("Expected rollback rejection")

        } catch CloudSyncError.rejected(409) {}
        XCTAssertEqual(try engine.outbox(peer: peer).map(\.id), [second.id])
        XCTAssertEqual(try engine.cloudSnapshot(peer: peer).confirmed, [first.id])
        XCTAssertEqual(try db.playlists().first?.title, "Second")
        try db.pool.close()
        let reopened = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let restoredEngine = try SyncEngine(library: reopened, actor: actor)
        XCTAssertEqual(try restoredEngine.cloudSnapshot(peer: peer).confirmed, [first.id])
        XCTAssertEqual(try restoredEngine.outbox(peer: peer).map(\.id), [second.id])
    }

    @MainActor func testSingleOperationLargerThanPageTargetMakesProgress() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try LibraryDatabase(url: root.appendingPathComponent("library.sqlite"))
        let engine = try SyncEngine(library: db, actor: actor)
        let track = Track(bvid: "large-page-fixture", title: "Fixture")
        let song = "00000000-0000-0000-0000-000000000011"
        let source = try engine.record(entity: "song:" + song, field: "source", value: SyncValue(source: SyncSource(songID: song, track: track)))
        let large = try engine.record(entity: "source:" + track.id, field: "lyrics", value: SyncValue(lyrics: LyricDocument(lines: [LyricLine(start: 0, end: 1, text: String(repeating: "x", count: 140 * 1024))])))
        let trailing = try engine.record(entity: "song:" + song, field: "liked", value: SyncValue(flag: true))
        let size = try JSONEncoder().encode(large).count
        XCTAssertGreaterThan(size, 128 * 1024)
        XCTAssertLessThan(size, 1024 * 1024)

        let profile = try CloudSyncProfile(endpoint: "https://example.invalid", serverID: realm, actor: actor, token: String(repeating: "a", count: 43))
        let session = try CloudSyncSession(profile: profile, engine: engine)
        for (index, expected) in [source, large, trailing].enumerated() {
            let more = try await session.step { _, request in
                XCTAssertEqual(request.operations.map(\.id), [expected.id])
                return LANSyncResponse(deviceID: self.realm, actor: self.realm, operations: [], acknowledged: [expected.id], remaining: false)
            }
            XCTAssertEqual(more, index < 2)
        }
        XCTAssertTrue(try engine.outbox(peer: "cloud:" + realm).isEmpty)
        XCTAssertEqual(try db.lyrics(trackID: track.id)?.lines.first?.text.count, 140 * 1024)
        let before = try engine.revision()
        XCTAssertThrowsError(try engine.record(entity: "source:" + track.id, field: "lyrics", value: SyncValue(lyrics: LyricDocument(lines: [LyricLine(start: 0, end: 1, text: String(repeating: "x", count: 1024 * 1024))]))))
        XCTAssertEqual(try engine.revision(), before)
        XCTAssertTrue(try engine.outbox(peer: "cloud:" + realm).isEmpty)
        XCTAssertEqual(try db.lyrics(trackID: track.id)?.lines.first?.text.count, 140 * 1024)
    }

}
