import XCTest
@testable import BBPlayerCore

final class ImportPacingTests: XCTestCase {
    @MainActor
    func testCancelledSearchDoesNotReserveAnExtraInterval() async throws {
        let client = BilibiliClient(importSearchInterval: .seconds(4))
        try await client.waitForImportSlot()
        let deadlines = WaitDeadlines()
        for _ in 0..<3 {
            let waiting = Task {
                try await client.waitForImportSlot { deadline in
                    deadlines.recorded.append(deadline)
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
            do {
                try await waiting.value
                XCTFail("Cancelled wait should not claim the slot")
            } catch is CancellationError {}
        }
        XCTAssertEqual(deadlines.recorded.count, 3)
        XCTAssertEqual(Set(deadlines.recorded).count, 1)
    }
}

@MainActor
private final class WaitDeadlines {
    var recorded: [ContinuousClock.Instant] = []
}
