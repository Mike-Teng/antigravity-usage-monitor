import Foundation
import XCTest
@testable import AntigravityUsageCore

final class TranscriptAnalyzerTests: XCTestCase {
    func testFormattingHelpers() {
        XCTAssertEqual(TranscriptAnalyzer.formatTokenCount(0), "0")
        XCTAssertEqual(TranscriptAnalyzer.formatTokenCount(-12), "0")
        XCTAssertEqual(TranscriptAnalyzer.formatTokenCount(850), "850")
        XCTAssertEqual(TranscriptAnalyzer.formatTokenCount(1500), "1.5K")
        XCTAssertEqual(TranscriptAnalyzer.formatTokenCount(2000), "2K")
        XCTAssertEqual(TranscriptAnalyzer.formatTokenCount(2_500_000), "2.5M")
        XCTAssertEqual(TranscriptAnalyzer.formatTokenCount(1_200_000_000), "1.2B")
        XCTAssertEqual(TranscriptAnalyzer.formatBurnRate(100_000), "100K/h")
    }

    func testExtractModelSelectionAndConversationTitle() {
        let modelMsg = "<USER_SETTINGS_CHANGE>\nThe user changed setting `Model Selection` from Gemini 3 Flash to Gemini 3.1 Pro (High). No need to comment on this change.\n</USER_SETTINGS_CHANGE>"
        XCTAssertEqual(
            TranscriptAnalyzer.extractModelFromUserInput(modelMsg),
            "Gemini 3.1 Pro (High)"
        )
        XCTAssertNil(TranscriptAnalyzer.extractModelFromUserInput("Just a regular message"))

        XCTAssertEqual(
            TranscriptAnalyzer.extractConversationTitle(
                "@[conversation:\"Previous Thread\"]\n/swarm   Optimize   token   burn   rate\nextra line",
                fallbackId: "abcdef123456"
            ),
            "Optimize token burn rate"
        )
        XCTAssertEqual(
            TranscriptAnalyzer.extractConversationTitle(
                "<USER_REQUEST>\nRefactor authentication middleware and persistent cache\n</USER_REQUEST>",
                fallbackId: "abcdef123456"
            ),
            "Refactor authentication middl…"
        )
        XCTAssertEqual(
            TranscriptAnalyzer.extractConversationTitle("", fallbackId: "abcdef123456"),
            "abcdef12"
        )
    }

    func testParseTranscriptLinesWindowFilteringAndModelSwitching() throws {
        let now = ISO8601DateFormatter().date(from: "2026-12-17T12:00:00Z")!
        let cutoff5h = now.addingTimeInterval(-5 * 3600)
        let cutoff1h = now.addingTimeInterval(-1 * 3600)

        let conv1Lines: [String] = [
            #"{"type":"USER_INPUT","content":"<USER_REQUEST>\nBuild analytics dashboard\n</USER_REQUEST>\n<USER_SETTINGS_CHANGE>\nThe user changed setting `Model Selection` from Default to Gemini 3.1 Pro.\n</USER_SETTINGS_CHANGE>"}"#,
            "malformed json line",
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T06:00:00Z","input_tokens":90000,"cache_read_tokens":0,"output_tokens":10000}"#,
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T09:00:00Z","input_tokens":20000,"cache_read_tokens":50000,"output_tokens":5000}"#,
            #"{"type":"USER_INPUT","text":"<USER_SETTINGS_CHANGE>\nThe user changed setting `Model Selection` from Gemini 3.1 Pro to Claude Sonnet 4.5.\n</USER_SETTINGS_CHANGE>"}"#,
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:30:00Z","input_tokens":10000,"cache_read_tokens":10000,"output_tokens":5000}"#
        ]

        let parsed5h = TranscriptAnalyzer.parseTranscriptLines(
            conv1Lines,
            conversationId: "conv-11112222",
            cutoff: cutoff5h,
            now: now
        )
        XCTAssertEqual(parsed5h.title, "Build analytics dashboard")
        XCTAssertEqual(parsed5h.turns, 2)
        XCTAssertEqual(parsed5h.totalTokens, 100_000)
        XCTAssertEqual(parsed5h.primaryModel, "Gemini 3.1 Pro")

        let parsed1h = TranscriptAnalyzer.parseTranscriptLines(
            conv1Lines,
            conversationId: "conv-11112222",
            cutoff: cutoff1h,
            now: now
        )
        XCTAssertEqual(parsed1h.turns, 1)
        XCTAssertEqual(parsed1h.totalTokens, 25_000)
        XCTAssertEqual(parsed1h.primaryModel, "Claude Sonnet 4.5")
    }

    func testAnalyzeDirectoryScansAndAggregatesBurnRateAndTopConversations() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("agy-transcript-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let now = ISO8601DateFormatter().date(from: "2026-12-17T12:00:00Z")!

        func writeTranscript(id: String, lines: [String], mtime: Date) throws {
            let logDir = tempRoot
                .appendingPathComponent(id, isDirectory: true)
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
            try fm.createDirectory(at: logDir, withIntermediateDirectories: true)
            let fileURL = logDir.appendingPathComponent("transcript.jsonl")
            try lines.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: mtime], ofItemAtPath: fileURL.path)
        }

        try writeTranscript(
            id: "conv-heavy",
            lines: [
                #"{"type":"USER_INPUT","text":"<USER_REQUEST>\nHeavy CI debugging session\n</USER_REQUEST>","model":"Gemini 3.1 Pro"}"#,
                #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:45:00Z","input_tokens":50000,"cache_read_tokens":100000,"output_tokens":25000}"#
            ],
            mtime: now.addingTimeInterval(-900)
        )
        try writeTranscript(
            id: "conv-light",
            lines: [
                #"{"type":"USER_INPUT","text":"<USER_REQUEST>\nQuick question\n</USER_REQUEST>","model":"Claude Sonnet 4.5"}"#,
                #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T10:00:00Z","input_tokens":10000,"cache_read_tokens":10000,"output_tokens":5000}"#
            ],
            mtime: now.addingTimeInterval(-7200)
        )
        try writeTranscript(
            id: "conv-stale",
            lines: [
                #"{"type":"USER_INPUT","text":"<USER_REQUEST>\nLast week thread\n</USER_REQUEST>","model":"Gemini 3.1 Pro"}"#,
                #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-10T10:00:00Z","input_tokens":999999,"cache_read_tokens":0,"output_tokens":1000}"#
            ],
            mtime: now.addingTimeInterval(-7 * 24 * 3600)
        )

        let analytics5h = TranscriptAnalyzer.analyze(window: .fiveHours, brainDir: tempRoot, now: now)
        XCTAssertEqual(analytics5h.totalTokens, 200_000)
        XCTAssertEqual(analytics5h.totalTurns, 2)
        XCTAssertEqual(analytics5h.burnRatePerHour, 40_000, accuracy: 0.01)
        XCTAssertEqual(analytics5h.models.count, 2)
        XCTAssertEqual(analytics5h.models[0].model, "Gemini 3.1 Pro")
        XCTAssertEqual(analytics5h.models[0].burnRatePerHour, 35_000, accuracy: 0.01)
        XCTAssertEqual(analytics5h.topConversations.count, 2)
        XCTAssertEqual(analytics5h.topConversations[0].conversationId, "conv-heavy")
        XCTAssertEqual(analytics5h.topConversations[0].title, "Heavy CI debugging session")
        XCTAssertEqual(analytics5h.topConversations[0].share, 0.875, accuracy: 0.001)
    }

    func testTaskBadgeTextFormatting() {
        XCTAssertEqual(TranscriptAnalyzer.formatTaskBadgeText(0), "")
        XCTAssertEqual(TranscriptAnalyzer.formatTaskBadgeText(-3), "")
        XCTAssertEqual(TranscriptAnalyzer.formatTaskBadgeText(1), "1")
        XCTAssertEqual(TranscriptAnalyzer.formatTaskBadgeText(9), "9")
        XCTAssertEqual(TranscriptAnalyzer.formatTaskBadgeText(10), "9+")
        XCTAssertEqual(TranscriptAnalyzer.formatTaskBadgeText(25), "9+")
    }

    func testIsTranscriptRunningHeuristics() {
        let now = ISO8601DateFormatter().date(from: "2026-12-17T12:00:00Z")!
        let recentMtime = now.addingTimeInterval(-60)
        let staleMtime = now.addingTimeInterval(-20 * 60)

        XCTAssertTrue(TranscriptAnalyzer.isTranscriptRunning([
            #"{"type":"USER_INPUT","created_at":"2026-12-17T11:58:00Z","content":"<USER_REQUEST>Build app</USER_REQUEST>"}"#
        ], mtime: recentMtime, now: now))

        XCTAssertTrue(TranscriptAnalyzer.isTranscriptRunning([
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:58:00Z","tool_calls":[{"name":"run_command"}]}"#
        ], mtime: recentMtime, now: now))

        XCTAssertTrue(TranscriptAnalyzer.isTranscriptRunning([
            #"{"type":"GENERIC","created_at":"2026-12-17T11:58:00Z","content":"Command exited with code 0"}"#
        ], mtime: recentMtime, now: now))

        XCTAssertFalse(TranscriptAnalyzer.isTranscriptRunning([
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:58:00Z","content":"Finished!"}"#
        ], mtime: recentMtime, now: now))

        XCTAssertFalse(TranscriptAnalyzer.isTranscriptRunning([
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:58:00Z","tool_calls":[{"name":"ask_question"}]}"#
        ], mtime: recentMtime, now: now))

        XCTAssertFalse(TranscriptAnalyzer.isTranscriptRunning([
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:58:00Z","tool_calls":[{"name":"swarm_wait"}]}"#
        ], mtime: recentMtime, now: now))

        XCTAssertFalse(TranscriptAnalyzer.isTranscriptRunning([
            #"{"type":"SYSTEM_MESSAGE","created_at":"2026-12-17T11:58:00Z","content":"[Notice] All your subagents and background tasks have been stopped due to server restart."}"#
        ], mtime: recentMtime, now: now))

        XCTAssertFalse(TranscriptAnalyzer.isTranscriptRunning([
            #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:58:00Z","tool_calls":[{"name":"run_command"}]}"#
        ], mtime: staleMtime, now: now))
    }

    func testDetectRunningSessionsInDirectory() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("agy-running-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let now = ISO8601DateFormatter().date(from: "2026-12-17T12:00:00Z")!

        func writeTranscript(id: String, lines: [String], mtime: Date) throws {
            let logDir = tempRoot
                .appendingPathComponent(id, isDirectory: true)
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
            try fm.createDirectory(at: logDir, withIntermediateDirectories: true)
            let fileURL = logDir.appendingPathComponent("transcript.jsonl")
            try lines.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: mtime], ofItemAtPath: fileURL.path)
        }

        try writeTranscript(
            id: "sess-running",
            lines: [
                #"{"type":"USER_INPUT","created_at":"2026-12-17T11:55:00Z","content":"<USER_REQUEST>\nFix CI tests\n</USER_REQUEST>"}"#,
                #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:59:00Z","model":"gemini-4-neon-high","tool_calls":[{"name":"run_command"}]}"#
            ],
            mtime: now.addingTimeInterval(-30)
        )
        try writeTranscript(
            id: "sess-idle",
            lines: [
                #"{"type":"USER_INPUT","created_at":"2026-12-17T11:50:00Z","content":"<USER_REQUEST>\nQuick chat\n</USER_REQUEST>"}"#,
                #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:58:00Z","content":"All set."}"#
            ],
            mtime: now.addingTimeInterval(-60)
        )
        try writeTranscript(
            id: "sess-stale",
            lines: [
                #"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:00:00Z","tool_calls":[{"name":"run_command"}]}"#
            ],
            mtime: now.addingTimeInterval(-30 * 60)
        )

        let snapshot = TranscriptAnalyzer.detectRunningSessions(brainDir: tempRoot, now: now, useCache: false)
        XCTAssertEqual(snapshot.count, 1)
        XCTAssertEqual(snapshot.sessions[0].conversationId, "sess-running")
        XCTAssertEqual(snapshot.sessions[0].title, "Fix CI tests")
        XCTAssertEqual(snapshot.sessions[0].model, "gemini-4-neon-high")
    }

    func testHeadTailSlicingAndMtimeCacheOnLargeTranscript() throws {
        TranscriptAnalyzer.clearRunningSessionCache()
        defer { TranscriptAnalyzer.clearRunningSessionCache() }

        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("agy-slice-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let now = ISO8601DateFormatter().date(from: "2026-12-17T12:00:00Z")!
        let logDir = tempRoot
            .appendingPathComponent("conv-large", isDirectory: true)
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
        try fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        let fileURL = logDir.appendingPathComponent("transcript.jsonl")

        var lines: [String] = [
            #"{"type":"USER_INPUT","created_at":"2026-12-17T11:00:00Z","content":"<USER_REQUEST>\nLarge multi-MB refactor\n</USER_REQUEST>"}"#
        ]
        let filler = #"{"type":"GENERIC","created_at":"2026-12-17T11:30:00Z","content":""# + String(repeating: "x", count: 1024) + #""}"#
        for _ in 0..<180 {
            lines.append(filler)
        }
        lines.append(#"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:59:00Z","model":"gemini-4-hydrogen-high","tool_calls":[{"name":"run_command"}]}"#)

        let mtime1 = now.addingTimeInterval(-30)
        try lines.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: mtime1], ofItemAtPath: fileURL.path)

        // First scan (cold cache): reads head + tail only and extracts real title + latest model
        let first = TranscriptAnalyzer.detectRunningSessions(brainDir: tempRoot, now: now, useCache: true)
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.sessions[0].title, "Large multi-MB refactor")
        XCTAssertEqual(first.sessions[0].model, "gemini-4-hydrogen-high")

        // Second scan (warm cache hit, same mtime & size)
        let second = TranscriptAnalyzer.detectRunningSessions(brainDir: tempRoot, now: now, useCache: true)
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second.sessions[0].title, "Large multi-MB refactor")

        // Cache expires cleanly when now advances past recency window
        let expired = TranscriptAnalyzer.detectRunningSessions(
            brainDir: tempRoot,
            now: now.addingTimeInterval(15 * 60),
            useCache: true
        )
        XCTAssertEqual(expired.count, 0)

        // Re-scan with updated file ending in idle PLANNER_RESPONSE invalidates cache
        lines.append(#"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:59:45Z","model":"gemini-4-hydrogen-high","content":"All done."}"#)
        let mtime2 = now.addingTimeInterval(-10)
        try lines.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: mtime2], ofItemAtPath: fileURL.path)

        let afterIdle = TranscriptAnalyzer.detectRunningSessions(brainDir: tempRoot, now: now, useCache: true)
        XCTAssertEqual(afterIdle.count, 0)

        // New USER_INPUT in the same conversation updates the running task title immediately (overrides cached older title)
        lines.append(#"{"type":"USER_INPUT","created_at":"2026-12-17T11:59:50Z","content":"<USER_REQUEST>\nCurrent turn task\n</USER_REQUEST>"}"#)
        lines.append(#"{"type":"PLANNER_RESPONSE","created_at":"2026-12-17T11:59:55Z","model":"gemini-4-neon-medium","tool_calls":[{"name":"run_command"}]}"#)
        let mtime3 = now.addingTimeInterval(-2)
        try lines.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: mtime3], ofItemAtPath: fileURL.path)

        let afterNewTurn = TranscriptAnalyzer.detectRunningSessions(brainDir: tempRoot, now: now, useCache: true)
        XCTAssertEqual(afterNewTurn.count, 1)
        XCTAssertEqual(afterNewTurn.sessions[0].title, "Current turn task")
        XCTAssertEqual(afterNewTurn.sessions[0].model, "gemini-4-neon-medium")
    }
}
