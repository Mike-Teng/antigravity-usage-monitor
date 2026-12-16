import Foundation
import XCTest
@testable import AntigravityUsageCore

final class UsageParserTests: XCTestCase {
    func testParseStandardPayloadAndSorting() {
        let now = ISO8601DateFormatter().date(from: "2026-12-15T13:00:00Z")!
        let json = """
        {
          "command": {
            "name": "usage",
            "status": "SUCCESS",
            "data": {
              "groups": [
                {
                  "id": "gemini",
                  "name": "Gemini Models (Flash & Pro)",
                  "buckets": [
                    {
                      "id": "7d",
                      "limit_type": "rolling_7d",
                      "remaining_fraction": 0.921,
                      "reset_time": "2026-12-18T17:00:00Z"
                    },
                    {
                      "id": "5h",
                      "limit_type": "rolling_5h",
                      "remaining_fraction": 0.854,
                      "reset_time": "2026-12-15T15:15:00Z"
                    }
                  ]
                }
              ]
            }
          }
        }
        """

        let snap = UsageParser.parsePayload(data: Data(json.utf8), fetchedAt: now)
        XCTAssertTrue(snap.isOK)
        XCTAssertEqual(snap.groups.count, 1)
        let group = snap.groups[0]
        XCTAssertEqual(group.buckets.map(\.label), ["5h", "Weekly"])
        XCTAssertEqual(group.buckets[0].remainingPercent, 85.4, accuracy: 0.1)
        XCTAssertEqual(group.buckets[0].formatCountdown(now: now), "2h15m")
        XCTAssertEqual(group.buckets[1].formatCountdown(now: now), "3d4h")
    }

    func testParseLiveV1531PayloadAndGeminiFilter() {
        let now = ISO8601DateFormatter().date(from: "2026-12-16T01:26:00Z")!
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.881,
                      "reset_time": "2026-12-21T06:47:34Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.982,
                      "reset_time": "2026-12-16T06:25:09Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 1
                    }
                  ]
                }
              ]
            }
          }
        }
        """

        let snap = UsageParser.parsePayload(data: Data(json.utf8), fetchedAt: now)
        XCTAssertTrue(snap.isOK)
        let geminiOnly = UsageParser.filterGroups(snap.groups, onlyGemini: true)
        XCTAssertEqual(geminiOnly.count, 1)
        XCTAssertEqual(geminiOnly[0].buckets.map(\.label), ["5h", "Weekly"])
        XCTAssertEqual(geminiOnly[0].buckets[0].remainingPercent, 98.2, accuracy: 0.1)
        XCTAssertEqual(geminiOnly[0].buckets[1].remainingPercent, 88.1, accuracy: 0.1)
    }

    func testParseErrorStatus() {
        let json = """
        {
          "command": {
            "name": "usage",
            "status": "ERROR",
            "error": "Not authenticated"
          }
        }
        """
        let snap = UsageParser.parsePayload(data: Data(json.utf8))
        XCTAssertFalse(snap.isOK)
        XCTAssertEqual(snap.error, "Not authenticated")
    }

    func testCountdownEdgeCases() {
        let now = ISO8601DateFormatter().date(from: "2026-12-15T13:00:00Z")!
        let soon = UsageBucket(id: "5h", label: "5h", remainingFraction: 0.5, resetTime: now.addingTimeInterval(-5))
        XCTAssertEqual(soon.formatCountdown(now: now), "Soon")

        let mins = UsageBucket(id: "5h", label: "5h", remainingFraction: 0.5, resetTime: now.addingTimeInterval(12 * 60))
        XCTAssertEqual(mins.formatCountdown(now: now), "12m")
    }

    func testDemoSnapshot() {
        let snap = UsageParser.buildDemoSnapshot()
        XCTAssertTrue(snap.isOK)
        XCTAssertTrue(snap.isDemo)
        XCTAssertGreaterThanOrEqual(snap.groups.count, 2)
        XCTAssertEqual(
            snap.groups[0].description,
            "Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Hydrogen"
        )
        XCTAssertEqual(
            snap.groups[1].description,
            "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5"
        )
    }

    func testParseGroupDescriptionTrimmingAndEmptyHandling() {
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "id": "gemini",
                  "name": "Gemini Models",
                  "description": "  Models within this group: Gemini 4 Neon, Gemini 4 Carbon  ",
                  "buckets": [
                    { "id": "5h", "window": "5h", "remaining_fraction": 0.89 }
                  ]
                },
                {
                  "id": "blank_desc",
                  "name": "Blank Desc",
                  "description": "   \\n\\t  ",
                  "buckets": [
                    { "id": "5h", "window": "5h", "remaining_fraction": 0.75 }
                  ]
                },
                {
                  "id": "no_desc",
                  "name": "No Desc",
                  "buckets": [
                    { "id": "5h", "window": "5h", "remaining_fraction": 0.50 }
                  ]
                }
              ]
            }
          }
        }
        """

        let snap = UsageParser.parsePayload(data: Data(json.utf8))
        XCTAssertTrue(snap.isOK)
        XCTAssertEqual(snap.groups.count, 3)
        XCTAssertEqual(
            snap.groups[0].description,
            "Models within this group: Gemini 4 Neon, Gemini 4 Carbon"
        )
        XCTAssertNil(snap.groups[1].description)
        XCTAssertNil(snap.groups[2].description)
    }

    func testBucketFormatTooltipWithAndWithoutResetTime() {
        let resetDate = ISO8601DateFormatter().date(from: "2026-12-17T02:56:00Z")!
        let withReset = UsageBucket(
            id: "5h",
            label: "5h",
            remainingFraction: 0.89,
            resetTime: resetDate
        )
        XCTAssertEqual(
            withReset.formatTooltip(timeZone: TimeZone(secondsFromGMT: 0)!),
            "Resets Dec 17, 02:56 · Remaining 89.0% · Used 11.0%"
        )

        let withoutReset = UsageBucket(
            id: "7d",
            label: "Weekly",
            remainingFraction: 1.0,
            resetTime: nil
        )
        XCTAssertEqual(
            withoutReset.formatTooltip(timeZone: TimeZone(secondsFromGMT: 0)!),
            "Remaining 100.0% · Used 0.0%"
        )
    }

    func testParseLiveV1532IntegerFractionAndOmittedResetTime() {
        let now = ISO8601DateFormatter().date(from: "2026-12-16T14:29:30Z")!
        let json = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "buckets": [
                    {
                      "id": "gemini-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 0.6739806532859802,
                      "reset_time": "2026-12-21T06:47:34Z"
                    },
                    {
                      "id": "gemini-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 0.9275663495063782,
                      "reset_time": "2026-12-16T18:56:10Z"
                    }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "buckets": [
                    {
                      "id": "3p-weekly",
                      "name": "Weekly Limit Remaining",
                      "window": "weekly",
                      "remaining_fraction": 1
                    },
                    {
                      "id": "3p-5h",
                      "name": "Five Hour Limit Remaining",
                      "window": "5h",
                      "remaining_fraction": 1
                    }
                  ]
                }
              ]
            }
          }
        }
        """

        let snap = UsageParser.parsePayload(data: Data(json.utf8), fetchedAt: now)
        XCTAssertTrue(snap.isOK)
        XCTAssertEqual(snap.groups.count, 2)
        XCTAssertEqual(snap.menuBarTitle, "93% · 67%")
        XCTAssertEqual(snap.primarySeverity, .ok)

        let claude = snap.groups[1]
        XCTAssertEqual(claude.buckets.map(\.label), ["5h", "Weekly"])
        XCTAssertEqual(claude.buckets[0].remainingPercent, 100.0, accuracy: 0.01)
        XCTAssertEqual(claude.buckets[0].formatCountdown(now: now), "--")
        XCTAssertEqual(claude.buckets[1].remainingPercent, 100.0, accuracy: 0.01)
        XCTAssertEqual(claude.buckets[1].formatCountdown(now: now), "--")
    }

    func testSeverityBoundaryThresholds() {
        XCTAssertEqual(UsageBucket(id: "a", label: "5h", remainingFraction: 0.41).severity, .ok)
        XCTAssertEqual(UsageBucket(id: "b", label: "5h", remainingFraction: 0.40).severity, .warn)
        XCTAssertEqual(UsageBucket(id: "c", label: "5h", remainingFraction: 0.16).severity, .warn)
        XCTAssertEqual(UsageBucket(id: "d", label: "5h", remainingFraction: 0.15).severity, .crit)
        XCTAssertEqual(UsageBucket(id: "e", label: "5h", remainingFraction: 0.0).severity, .crit)
    }

    func testParseJSONSurroundedByLogLines() {
        let noisyOutput = """
        I1216 22:29:35 Starting language server process
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"id":"gemini","name":"Gemini Models","buckets":[{"id":"5h","window":"5h","remaining_fraction":0.75}]}]}}}
        W1216 22:29:36 Cleanup complete
        """
        let snap = UsageParser.parsePayload(data: Data(noisyOutput.utf8))
        XCTAssertTrue(snap.isOK)
        XCTAssertEqual(snap.groups.count, 1)
        XCTAssertEqual(snap.menuBarTitle, "5h 75%")
    }

    func testMalformedJSONAndEmptyGroupsErrors() {
        let malformed = UsageParser.parsePayload(data: Data("not-json-at-all".utf8))
        XCTAssertFalse(malformed.isOK)
        XCTAssertEqual(malformed.error, "Failed to parse JSON from agy")

        let emptyGroups = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[]}}}
        """
        let emptySnap = UsageParser.parsePayload(data: Data(emptyGroups.utf8))
        XCTAssertFalse(emptySnap.isOK)
        XCTAssertEqual(emptySnap.error, "No quota data returned for this account")

        let boolFraction = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"id":"gemini","name":"Gemini Models","buckets":[{"id":"5h","window":"5h","remaining_fraction":true}]}]}}}
        """
        let boolSnap = UsageParser.parsePayload(data: Data(boolFraction.utf8))
        XCTAssertFalse(boolSnap.isOK)
    }

    func testSnapshotMenuBarTitleAndPrimarySeverity() {
        let errorSnap = UsageSnapshot(error: "Auth required")
        XCTAssertEqual(errorSnap.menuBarTitle, "AGY !")
        XCTAssertEqual(errorSnap.primarySeverity, .warn)

        let emptySnap = UsageSnapshot(groups: [])
        XCTAssertEqual(emptySnap.menuBarTitle, "AGY")
        XCTAssertEqual(emptySnap.primarySeverity, .ok)

        let fiveHOnly = UsageSnapshot(groups: [
            ModelGroupUsage(
                id: "gemini",
                name: "Gemini Models",
                buckets: [UsageBucket(id: "5h", label: "5h", remainingFraction: 0.35)]
            )
        ])
        XCTAssertEqual(fiveHOnly.menuBarTitle, "5h 35%")
        XCTAssertEqual(fiveHOnly.primarySeverity, .warn)

        let weeklyOnly = UsageSnapshot(groups: [
            ModelGroupUsage(
                id: "gemini",
                name: "Gemini Models",
                buckets: [UsageBucket(id: "7d", label: "Weekly", remainingFraction: 0.80)]
            )
        ])
        XCTAssertEqual(weeklyOnly.menuBarTitle, "W 80%")
        XCTAssertEqual(weeklyOnly.primarySeverity, .ok)

        let mixedSeverity = UsageSnapshot(groups: [
            ModelGroupUsage(
                id: "gemini",
                name: "Gemini Models",
                buckets: [
                    UsageBucket(id: "5h", label: "5h", remainingFraction: 0.90),
                    UsageBucket(id: "7d", label: "Weekly", remainingFraction: 0.12)
                ]
            )
        ])
        XCTAssertEqual(mixedSeverity.menuBarTitle, "90% · 12%")
        XCTAssertEqual(mixedSeverity.primarySeverity, .crit)
    }
}
