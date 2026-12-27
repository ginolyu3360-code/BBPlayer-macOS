import Foundation
import XCTest
import BBPlayerCore
@testable import BBPlayerMac

final class CloudSyncControllerTests: XCTestCase {
    @MainActor func testSavedConfigurationRecoveryManualRetryAndFailedClear() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = try AppModel(dataRoot: root)
        let suite = "cloud-controller-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let realm = "00000000-0000-0000-0000-000000000001"
        let profile = try CloudSyncProfile(endpoint: "https://example.invalid", serverID: realm,
                                           actor: XCTUnwrap(model.sync).actor, token: String(repeating: "c", count: 43))
        var saved: String? = String(decoding: try JSONEncoder().encode(profile), as: UTF8.self)
        var deleteFails = true
        var rejected = true
        var calls = 0
        defaults.set(true, forKey: "cloud-sync-enabled")
        let controller = LANSyncController(model: model, defaults: defaults, readCloud: { interactive in
            if !interactive { throw CloudSyncError.invalidProfile }
            return saved
        }, writeCloud: { saved = $0 }, deleteCloud: {
            if deleteFails { throw CloudSyncError.invalidProfile }
            saved = nil
        }, cloudTransport: { _, _ in
            calls += 1
            if rejected { throw CloudSyncError.rejected(409) }
            // Decode the wire response rather than rely on a non-public memberwise initializer.
            return try JSONDecoder().decode(LANSyncResponse.self, from: Data("""
                {"version":1,"deviceID":"\(realm)","actor":"\(realm)","operations":[],"acknowledged":[],"remaining":false}
                """.utf8))
        })
        defer { controller.shutdown() }
        controller.resumeCloud()
        XCTAssertTrue(controller.cloudConfigured)
        XCTAssertTrue(controller.cloudBlocked)
        XCTAssertFalse(controller.cloudEnabled)
        XCTAssertEqual(calls, 0)
        controller.syncCloudNow()
        for _ in 0..<100 where !controller.cloudBlocked { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(controller.cloudBlocked)
        XCTAssertEqual(calls, 1)
        controller.scheduleCloud()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(calls, 1)
        rejected = false
        controller.syncCloudNow()
        for _ in 0..<100 where calls < 2 || controller.cloudBusy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(calls, 2)
        XCTAssertFalse(controller.cloudBlocked)
        XCTAssertEqual(controller.cloudStatus, "已同步")
        controller.syncCloudNow()
        for _ in 0..<100 where calls < 3 || controller.cloudBusy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(calls, 3)
        controller.shutdown()
        XCTAssertTrue(defaults.bool(forKey: "cloud-sync-enabled"))
        controller.stopCloud(forget: true)
        XCTAssertTrue(controller.cloudConfigured)
        XCTAssertNotNil(saved)
        deleteFails = false
        controller.stopCloud(forget: true)
        XCTAssertFalse(controller.cloudConfigured)
        XCTAssertNil(saved)
        XCTAssertFalse(defaults.bool(forKey: "cloud-sync-configured"))
    }
}
