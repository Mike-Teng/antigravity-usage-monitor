import Foundation
import XCTest
@testable import AntigravityUsageCore

final class QuotaAlertTrackerTests: XCTestCase {
    private func makeSnapshot(
        groupId: String = "gemini",
        groupName: String = "Gemini Models",
        bucketId: String = "5h",
        bucketLabel: String = "5h",
        remaining: Double
    ) -> UsageSnapshot {
        UsageSnapshot(
            groups: [
                ModelGroupUsage(
                    id: groupId,
                    name: groupName,
                    buckets: [
                        UsageBucket(id: bucketId, label: bucketLabel, remainingFraction: remaining)
                    ]
                )
            ]
        )
    }

    func testInitialLowTriggersOnceWithoutDuplicateSpam() {
        var tracker = QuotaAlertTracker()

        // Starting above threshold produces no alert
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.50)).isEmpty)

        // Crossing to <= 0.20 (exact boundary 0.20) fires .lowQuota once
        let lowEvents = tracker.evaluate(makeSnapshot(remaining: 0.20))
        XCTAssertEqual(lowEvents.count, 1)
        XCTAssertEqual(lowEvents[0].key, "gemini:5h")
        XCTAssertEqual(lowEvents[0].kind, .lowQuota)
        XCTAssertEqual(lowEvents[0].remainingPercent, 20.0, accuracy: 0.01)

        // Repeated low polls do NOT re-fire
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.18)).isEmpty)
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.05)).isEmpty)
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.00)).isEmpty)
    }

    func testHysteresisAndRearmAboveThirtyPercent() {
        var tracker = QuotaAlertTracker()

        // Initial low directly on first poll
        let first = tracker.evaluate(makeSnapshot(remaining: 0.15))
        XCTAssertEqual(first.map(\.kind), [.lowQuota])

        // Rising into deadband (0.20 < x <= 0.30) must NOT re-arm
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.25)).isEmpty)
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.30)).isEmpty)
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.15)).isEmpty)

        // Rising above 0.30 re-arms low-quota alert (without firing recovery yet)
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.31)).isEmpty)

        // Dropping back to <= 0.20 fires .lowQuota again
        let second = tracker.evaluate(makeSnapshot(remaining: 0.19))
        XCTAssertEqual(second.map(\.kind), [.lowQuota])
    }

    func testRecoveryAlertFiresOnceAtOrAbove95Percent() {
        var tracker = QuotaAlertTracker()

        // High initial quota never triggers recovery
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 1.00)).isEmpty)
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.95)).isEmpty)

        // Drop low -> fires .lowQuota
        XCTAssertEqual(tracker.evaluate(makeSnapshot(remaining: 0.12)).map(\.kind), [.lowQuota])

        // Partial recovery below 0.95 -> no alert
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.50)).isEmpty)
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 0.94)).isEmpty)

        // Reach >= 0.95 -> fires .recovered once
        let recovered = tracker.evaluate(makeSnapshot(remaining: 0.95))
        XCTAssertEqual(recovered.count, 1)
        XCTAssertEqual(recovered[0].key, "gemini:5h")
        XCTAssertEqual(recovered[0].kind, .recovered)
        XCTAssertEqual(recovered[0].remainingPercent, 95.0, accuracy: 0.01)

        // Staying high does NOT re-fire .recovered
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 1.00)).isEmpty)
    }

    func testDirectJumpFromLowToFullRecoveryFiresRecoveredOnce() {
        var tracker = QuotaAlertTracker()

        XCTAssertEqual(tracker.evaluate(makeSnapshot(remaining: 0.10)).map(\.kind), [.lowQuota])
        let recovered = tracker.evaluate(makeSnapshot(remaining: 1.00))
        XCTAssertEqual(recovered.map(\.kind), [.recovered])
        XCTAssertTrue(tracker.evaluate(makeSnapshot(remaining: 1.00)).isEmpty)
    }

    func testErrorSnapshotAndMultipleBucketsIndependence() {
        var tracker = QuotaAlertTracker()

        let multi = UsageSnapshot(
            groups: [
                ModelGroupUsage(
                    id: "gemini",
                    name: "Gemini Models",
                    buckets: [
                        UsageBucket(id: "5h", label: "5h", remainingFraction: 0.15),
                        UsageBucket(id: "7d", label: "Weekly", remainingFraction: 0.80)
                    ]
                ),
                ModelGroupUsage(
                    id: "claude",
                    name: "Claude",
                    buckets: [
                        UsageBucket(id: "5h", label: "5h", remainingFraction: 0.18)
                    ]
                )
            ]
        )

        let events = tracker.evaluate(multi)
        XCTAssertEqual(events.map(\.key), ["gemini:5h", "claude:5h"])
        XCTAssertEqual(events.map(\.kind), [.lowQuota, .lowQuota])

        // Error snapshot does not emit alerts or clear state
        let errSnap = UsageSnapshot(error: "Offline")
        XCTAssertTrue(tracker.evaluate(errSnap).isEmpty)

        // Still suppressed on next low poll after error
        XCTAssertTrue(tracker.evaluate(multi).isEmpty)
    }
}
