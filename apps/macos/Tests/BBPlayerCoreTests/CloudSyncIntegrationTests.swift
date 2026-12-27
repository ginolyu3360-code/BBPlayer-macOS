import XCTest
@testable import BBPlayerCore

/// The production client state machines and three SQLite databases communicate
/// through the actual Go HTTP handler via child-process stdin/stdout, not sockets.
final class CloudSyncIntegrationTests: XCTestCase {
    private let actor = "00000000-0000-0000-0000-000000000001"
    private let realm = "00000000-0000-0000-0000-000000000099"

    private func run(_ executable: String, _ arguments: [String], environment: [String: String], input: Data = Data()) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        let output = Pipe(), source = Pipe()
        process.standardOutput = output
        process.standardInput = source
        process.standardError = FileHandle.standardError
        try process.run()
        source.fileHandleForWriting.write(input)
        try source.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "CloudIntegration", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: String(decoding: data, as: UTF8.self)])
        }
        return data
    }

    @MainActor func testActualHandlerWithBothClientEnginesAndRollback() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let bridge = env["BBPLAYER_TEST_BRIDGE_BIN"], let node = env["BBPLAYER_TEST_NODE"] else {
            throw XCTSkip("Run with the opt-in local integration bridge and cached Node executable")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("bbplayer-cloud-integration-v1".utf8).write(to: root.appendingPathComponent(".bbplayer-cloud-fixture"))
        let server = root.appendingPathComponent("server.sqlite"), rolledBack = root.appendingPathComponent("server-old.sqlite")
        let mobile = root.appendingPathComponent("mobile.sqlite")
        let oldMac = root.appendingPathComponent("old-mac.sqlite")
        let db = try LibraryDatabase(url: root.appendingPathComponent("mac.sqlite"))
        let engine = try SyncEngine(library: db, actor: actor)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/sync-v1.json")
        let seed = try JSONDecoder().decode(SyncSeed.self, from: Data(contentsOf: fixture))
        try engine.applySeed(seed)
        let entity = seed.operations[1].entity
        let peer = "cloud:" + realm
        let profile = try CloudSyncProfile(endpoint: "https://example.invalid", serverID: realm, actor: actor, token: String(repeating: "a", count: 43))
        let session = try CloudSyncSession(profile: profile, engine: engine)

        struct Envelope: Decodable {
            let status: Int
            let body: LANSyncResponse?
            private enum CodingKeys: String, CodingKey { case status, body }
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                status = try container.decode(Int.self, forKey: .status)
                body = status == 200 ? try container.decode(LANSyncResponse.self, forKey: .body) : nil
            }
        }
        func exchange(_ request: CloudSyncRequest, at path: URL = server) throws -> LANSyncResponse {
            let data = try run(bridge, ["-test.run=^TestLocalCloudBridge$"], environment: [
                "BBPLAYER_TEST_BRIDGE_DB": path.path, "BBPLAYER_TEST_BRIDGE_ACTOR": actor
            ], input: JSONEncoder().encode(request))
            let prefix = "BBPLAYER_RESPONSE="
            let line = try XCTUnwrap(String(decoding: data, as: UTF8.self).split(separator: "\n").first(where: { $0.hasPrefix(prefix) }))
            let envelope = try JSONDecoder().decode(Envelope.self, from: Data(line.dropFirst(prefix.count).utf8))
            guard envelope.status == 200 else { throw CloudSyncError.rejected(envelope.status) }
            return try XCTUnwrap(envelope.body)
        }
        func drain(_ session: CloudSyncSession) async throws {
            for _ in 0..<10 {
                let more = try await session.step { _, request in try exchange(request) }
                if !more { return }
            }
            XCTFail("Sync failed to quiesce")
        }
        func android(_ phase: String, at path: URL = server) throws {
            let apps = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let testFile = apps.appendingPathComponent("mobile/tests/sync-projection.test.mjs")
            _ = try run(node, ["--test", "--test-name-pattern=cross-client Go handler peer", testFile.path], environment: [
                "BBPLAYER_TEST_BRIDGE_DB": path.path, "BBPLAYER_TEST_BRIDGE_BIN": bridge,
                "BBPLAYER_TEST_MOBILE_DB": mobile.path, "BBPLAYER_TEST_PHASE": phase
            ])
        }
        // Server commits the upload; the response is discarded before local ACK.
        do {
            _ = try await session.step { _, request in
                _ = try exchange(request)
                throw CloudSyncError.rejected(503)
            }
            XCTFail("Expected interrupted exchange")
        } catch CloudSyncError.rejected(503) {}
        XCTAssertEqual(try engine.outbox(peer: peer).count, seed.operations.count)
        try await drain(session)
        XCTAssertTrue(try engine.outbox(peer: peer).isEmpty)

        // The helper closes its sole SQLite connection on every request. Do not
        // copy a still-live WAL; require the close to have checkpointed it.
        let wal = URL(fileURLWithPath: server.path + "-wal")
        if FileManager.default.fileExists(atPath: wal.path) {
            XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: wal.path)[.size] as? NSNumber)?.intValue, 0)
        }
        try FileManager.default.copyItem(at: server, to: rolledBack)
        try DatabaseSnapshot.create(from: db.pool, at: oldMac)
        _ = try engine.record(entity: "source:bilibili:fixture:video", field: "lyrics", value: SyncValue(lyrics: LyricDocument(lines: [LyricLine(start: 0, end: 1, text: String(repeating: "x", count: 140 * 1024))])))
        _ = try engine.record(entity: seed.operations[0].entity, field: "liked", value: SyncValue(flag: true))
        try await drain(session)
        try android("prepare")
        _ = try engine.record(entity: entity, field: "title", value: SyncValue(text: "Mac offline edit"))
        try await drain(session)
        try android("upload")
        try await drain(session)
        let conflict = try XCTUnwrap(engine.conflicts().first(where: { $0.entity == entity && $0.field == "title" }))
        XCTAssertEqual(Set(conflict.variants.compactMap { $0.value.text }), Set(["Mac offline edit", "Android offline edit"]))
        try android("resolve")
        try await drain(session)
        XCTAssertEqual(try db.playlists().first?.title, "Android offline edit")
        XCTAssertTrue(try engine.conflicts().isEmpty)
        XCTAssertTrue(try engine.outbox(peer: peer).isEmpty)

        try android("rollback", at: rolledBack)
        try android("recover")
        try await drain(session)
        XCTAssertEqual(try db.playlists().first?.title, "Android pending after rollback")
        let pending = try engine.record(entity: entity, field: "title", value: SyncValue(text: "Pending after rollback"))
        let before = try engine.cloudSnapshot(peer: peer)
        do {
            _ = try await session.step { _, request in try exchange(request, at: rolledBack) }
            XCTFail("Expected server rollback rejection")
        } catch CloudSyncError.rejected(409) {}
        XCTAssertEqual(try engine.cloudSnapshot(peer: peer).confirmed, before.confirmed)
        XCTAssertEqual(try engine.outbox(peer: peer).map(\.id), [pending.id])
        XCTAssertEqual(try db.playlists().first?.title, "Pending after rollback")
        try await drain(session)

        // An independently reopened old client cannot silently claim success.
        let oldDB = try LibraryDatabase(url: oldMac)
        let oldEngine = try SyncEngine(library: oldDB, actor: actor)
        let oldSession = try CloudSyncSession(profile: profile, engine: oldEngine)
        do {
            _ = try await oldSession.step { _, request in try exchange(request) }
            XCTFail("Expected client rollback rejection")
        } catch CloudSyncError.rejected(409) {}
        XCTAssertEqual(try oldDB.playlists().first?.title, "Fixture playlist")
        XCTAssertTrue(try oldEngine.outbox(peer: peer).isEmpty)
        XCTAssertEqual(try oldEngine.cloudSnapshot(peer: peer).confirmed, [seed.operations.last!.id])
    }
}
