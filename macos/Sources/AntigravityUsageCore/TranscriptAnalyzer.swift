import Foundation

public enum TranscriptWindow: Int, CaseIterable, Identifiable, Sendable {
    case oneHour = 1
    case fiveHours = 5
    case twentyFourHours = 24
    case sevenDays = 168

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .oneHour: return "1h"
        case .fiveHours: return "5h"
        case .twentyFourHours: return "24h"
        case .sevenDays: return "7d"
        }
    }

    public var hours: Double { Double(rawValue) }
}

public struct ModelTokenStat: Identifiable, Equatable, Sendable {
    public let id: String
    public let model: String
    public let inputTokens: Int
    public let cacheReadTokens: Int
    public let outputTokens: Int
    public let totalTokens: Int
    public let turns: Int
    public let burnRatePerHour: Double
    public let share: Double

    public init(
        model: String,
        inputTokens: Int,
        cacheReadTokens: Int,
        outputTokens: Int,
        totalTokens: Int,
        turns: Int,
        burnRatePerHour: Double,
        share: Double
    ) {
        self.id = model
        self.model = model
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.turns = turns
        self.burnRatePerHour = burnRatePerHour
        self.share = share
    }
}

public struct ConversationTokenStat: Identifiable, Equatable, Sendable {
    public let id: String
    public let conversationId: String
    public let title: String
    public let primaryModel: String
    public let totalTokens: Int
    public let turns: Int
    public let share: Double

    public init(
        conversationId: String,
        title: String,
        primaryModel: String,
        totalTokens: Int,
        turns: Int,
        share: Double
    ) {
        self.id = conversationId
        self.conversationId = conversationId
        self.title = title
        self.primaryModel = primaryModel
        self.totalTokens = totalTokens
        self.turns = turns
        self.share = share
    }
}

public struct TranscriptAnalytics: Equatable, Sendable {
    public let window: TranscriptWindow
    public let totalTokens: Int
    public let totalTurns: Int
    public let burnRatePerHour: Double
    public let models: [ModelTokenStat]
    public let topConversations: [ConversationTokenStat]
    public let scannedAt: Date

    public init(
        window: TranscriptWindow,
        totalTokens: Int,
        totalTurns: Int,
        burnRatePerHour: Double,
        models: [ModelTokenStat],
        topConversations: [ConversationTokenStat],
        scannedAt: Date = Date()
    ) {
        self.window = window
        self.totalTokens = totalTokens
        self.totalTurns = totalTurns
        self.burnRatePerHour = burnRatePerHour
        self.models = models
        self.topConversations = topConversations
        self.scannedAt = scannedAt
    }
}

public struct ParsedModelBucket: Equatable, Sendable {
    public var model: String
    public var inputTokens: Int = 0
    public var cacheReadTokens: Int = 0
    public var outputTokens: Int = 0
    public var totalTokens: Int = 0
    public var turns: Int = 0

    public init(
        model: String,
        inputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        outputTokens: Int = 0,
        totalTokens: Int = 0,
        turns: Int = 0
    ) {
        self.model = model
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.turns = turns
    }
}

public struct ParsedConversation: Equatable, Sendable {
    public let conversationId: String
    public let title: String
    public let totalTokens: Int
    public let inputTokens: Int
    public let cacheReadTokens: Int
    public let outputTokens: Int
    public let turns: Int
    public let primaryModel: String
    public let lastActivity: Date?
    public let byModel: [String: ParsedModelBucket]

    public init(
        conversationId: String,
        title: String,
        totalTokens: Int,
        inputTokens: Int,
        cacheReadTokens: Int,
        outputTokens: Int,
        turns: Int,
        primaryModel: String,
        lastActivity: Date?,
        byModel: [String: ParsedModelBucket]
    ) {
        self.conversationId = conversationId
        self.title = title
        self.totalTokens = totalTokens
        self.inputTokens = inputTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.turns = turns
        self.primaryModel = primaryModel
        self.lastActivity = lastActivity
        self.byModel = byModel
    }
}

public enum TranscriptAnalyzer {
    private static let modelChangeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"The user changed setting [`'"]?Model Selection[`'"]? from .+? to (.+?)(?:\.(?=\s|<|$)|(?=\n|$))"#
    )
    private static let userRequestRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"<USER_REQUEST>([\s\S]*?)</USER_REQUEST>"#
    )
    private static let leadingConversationMentionRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^\s*(?:@\[conversation:"[^"]*"\]\s*)+"#,
        options: [.caseInsensitive]
    )
    private static let leadingSwarmCommandRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^\s*/swarm\b\s*"#,
        options: [.caseInsensitive]
    )

    public static func formatTokenCount(_ count: Double) -> String {
        guard count.isFinite, count > 0 else {
            return "0"
        }
        if count >= 1_000_000_000 {
            return formatScaled(count / 1_000_000_000, suffix: "B")
        }
        if count >= 1_000_000 {
            return formatScaled(count / 1_000_000, suffix: "M")
        }
        if count >= 1_000 {
            return formatScaled(count / 1_000, suffix: "K")
        }
        return "\(Int(count.rounded()))"
    }

    private static func formatScaled(_ value: Double, suffix: String) -> String {
        var formatted = String(format: "%.1f", value)
        if formatted.hasSuffix(".0") {
            formatted.removeLast(2)
        }
        return "\(formatted)\(suffix)"
    }

    public static func formatBurnRate(_ tokensPerHour: Double) -> String {
        "\(formatTokenCount(tokensPerHour))/h"
    }

    public static func extractModelFromUserInput(_ text: String) -> String? {
        guard !text.isEmpty, let regex = modelChangeRegex else {
            return nil
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard
            let match = regex.firstMatch(in: text, range: nsRange),
            match.numberOfRanges > 1,
            let captureRange = Range(match.range(at: 1), in: text)
        else {
            return nil
        }
        let model = String(text[captureRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty ? nil : model
    }

    public static func extractConversationTitle(_ text: String, fallbackId: String) -> String {
        let fallback = String(fallbackId.prefix(8))
        let safeFallback = fallback.isEmpty ? "unknown" : fallback
        guard !text.isEmpty else {
            return safeFallback
        }

        var body = text
        if let regex = userRequestRegex {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if
                let match = regex.firstMatch(in: text, range: range),
                match.numberOfRanges > 1,
                let bodyRange = Range(match.range(at: 1), in: text)
            {
                body = String(text[bodyRange])
            }
        }

        if let mentionRegex = leadingConversationMentionRegex {
            let range = NSRange(body.startIndex..<body.endIndex, in: body)
            body = mentionRegex.stringByReplacingMatches(in: body, range: range, withTemplate: "")
        }
        if let swarmRegex = leadingSwarmCommandRegex {
            let range = NSRange(body.startIndex..<body.endIndex, in: body)
            body = swarmRegex.stringByReplacingMatches(in: body, range: range, withTemplate: "")
        }

        for rawLine in body.components(separatedBy: .newlines) {
            let collapsed = rawLine
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !collapsed.isEmpty {
                if collapsed.count > 30 {
                    return "\(collapsed.prefix(29))…"
                }
                return collapsed
            }
        }
        return safeFallback
    }

    public static func parseTranscriptLines(
        _ lines: [String],
        conversationId: String,
        cutoff: Date,
        now: Date = Date()
    ) -> ParsedConversation {
        let isoWithFractional = ISO8601DateFormatter()
        isoWithFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStandard = ISO8601DateFormatter()
        isoStandard.formatOptions = [.withInternetDateTime]

        let maxDate = now.addingTimeInterval(60)
        let fallbackPrefix = String(conversationId.prefix(8))

        var currentModel = "Default"
        var title: String?
        var byModel: [String: ParsedModelBucket] = [:]
        var totalTokens = 0
        var inputTokens = 0
        var cacheReadTokens = 0
        var outputTokens = 0
        var turns = 0
        var lastActivity: Date?

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let lineData = trimmed.data(using: .utf8) else {
                continue
            }
            guard
                let obj = try? JSONSerialization.jsonObject(with: lineData),
                let entry = obj as? [String: Any],
                let type = entry["type"] as? String
            else {
                continue
            }

            if type == "USER_INPUT" {
                let text = (entry["content"] as? String) ?? (entry["text"] as? String) ?? ""
                if title == nil && !text.isEmpty {
                    let candidate = extractConversationTitle(text, fallbackId: conversationId)
                    if candidate != fallbackPrefix && candidate != "unknown" {
                        title = candidate
                    }
                }
                if let switched = extractModelFromUserInput(text) {
                    currentModel = switched
                } else if let explicit = (entry["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !explicit.isEmpty {
                    currentModel = explicit
                }
                continue
            }

            if type == "PLANNER_RESPONSE" {
                guard let createdAtRaw = entry["created_at"] as? String else {
                    continue
                }
                let timestamp = isoWithFractional.date(from: createdAtRaw) ?? isoStandard.date(from: createdAtRaw)
                guard let ts = timestamp, ts >= cutoff, ts <= maxDate else {
                    continue
                }

                let explicitModel = (entry["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let modelName = (explicitModel?.isEmpty == false) ? explicitModel! : currentModel

                let inp = safeInt(entry["input_tokens"])
                let cache = safeInt(entry["cache_read_tokens"])
                let out = safeInt(entry["output_tokens"])
                let total = inp + cache + out

                var bucket = byModel[modelName] ?? ParsedModelBucket(model: modelName)
                bucket.inputTokens += inp
                bucket.cacheReadTokens += cache
                bucket.outputTokens += out
                bucket.totalTokens += total
                bucket.turns += 1
                byModel[modelName] = bucket

                inputTokens += inp
                cacheReadTokens += cache
                outputTokens += out
                totalTokens += total
                turns += 1
                if lastActivity == nil || ts > lastActivity! {
                    lastActivity = ts
                }
            }
        }

        var primaryModel = currentModel
        var bestTokens = -1
        for (_, bucket) in byModel where bucket.totalTokens > bestTokens {
            bestTokens = bucket.totalTokens
            primaryModel = bucket.model
        }

        let resolvedTitle = title ?? (fallbackPrefix.isEmpty ? "unknown" : fallbackPrefix)
        return ParsedConversation(
            conversationId: conversationId,
            title: resolvedTitle,
            totalTokens: totalTokens,
            inputTokens: inputTokens,
            cacheReadTokens: cacheReadTokens,
            outputTokens: outputTokens,
            turns: turns,
            primaryModel: primaryModel,
            lastActivity: lastActivity,
            byModel: byModel
        )
    }

    public static func aggregate(
        _ parsed: [ParsedConversation],
        window: TranscriptWindow,
        now: Date = Date()
    ) -> TranscriptAnalytics {
        let active = parsed.filter { $0.turns > 0 }
        var grandTotal = 0
        var totalTurns = 0
        var modelMap: [String: ParsedModelBucket] = [:]

        for conv in active {
            grandTotal += conv.totalTokens
            totalTurns += conv.turns
            for (modelKey, bucket) in conv.byModel {
                var agg = modelMap[modelKey] ?? ParsedModelBucket(model: bucket.model)
                agg.inputTokens += bucket.inputTokens
                agg.cacheReadTokens += bucket.cacheReadTokens
                agg.outputTokens += bucket.outputTokens
                agg.totalTokens += bucket.totalTokens
                agg.turns += bucket.turns
                modelMap[modelKey] = agg
            }
        }

        let hours = max(1.0, window.hours)
        let denom = grandTotal > 0 ? Double(grandTotal) : 1.0

        let models = modelMap.values
            .map { bucket in
                ModelTokenStat(
                    model: bucket.model,
                    inputTokens: bucket.inputTokens,
                    cacheReadTokens: bucket.cacheReadTokens,
                    outputTokens: bucket.outputTokens,
                    totalTokens: bucket.totalTokens,
                    turns: bucket.turns,
                    burnRatePerHour: Double(bucket.totalTokens) / hours,
                    share: grandTotal > 0 ? Double(bucket.totalTokens) / denom : 0
                )
            }
            .sorted {
                if $0.totalTokens != $1.totalTokens {
                    return $0.totalTokens > $1.totalTokens
                }
                return $0.model < $1.model
            }

        let topConversations = active
            .sorted {
                if $0.totalTokens != $1.totalTokens {
                    return $0.totalTokens > $1.totalTokens
                }
                return ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast)
            }
            .prefix(4)
            .map { conv in
                ConversationTokenStat(
                    conversationId: conv.conversationId,
                    title: conv.title,
                    primaryModel: conv.primaryModel,
                    totalTokens: conv.totalTokens,
                    turns: conv.turns,
                    share: grandTotal > 0 ? Double(conv.totalTokens) / denom : 0
                )
            }

        return TranscriptAnalytics(
            window: window,
            totalTokens: grandTotal,
            totalTurns: totalTurns,
            burnRatePerHour: Double(grandTotal) / hours,
            models: models,
            topConversations: topConversations,
            scannedAt: now
        )
    }

    public static func analyze(
        window: TranscriptWindow,
        brainDir: URL? = nil,
        now: Date = Date()
    ) -> TranscriptAnalytics {
        let fm = FileManager.default
        let rootURL = brainDir ?? fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity", isDirectory: true)
            .appendingPathComponent("brain", isDirectory: true)

        guard let entries = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return aggregate([], window: window, now: now)
        }

        let cutoff = now.addingTimeInterval(-window.hours * 3600)
        var parsed: [ParsedConversation] = []

        for dirURL in entries {
            let isDir = (try? dirURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }

            let transcriptURL = dirURL
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
                .appendingPathComponent("transcript.jsonl", isDirectory: false)

            guard fm.fileExists(atPath: transcriptURL.path) else { continue }
            if let mtime = (try? transcriptURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
               mtime < cutoff {
                continue
            }

            guard let content = try? String(contentsOf: transcriptURL, encoding: .utf8) else {
                continue
            }
            let lines = content.components(separatedBy: .newlines)
            let conv = parseTranscriptLines(
                lines,
                conversationId: dirURL.lastPathComponent,
                cutoff: cutoff,
                now: now
            )
            if conv.turns > 0 {
                parsed.append(conv)
            }
        }

        return aggregate(parsed, window: window, now: now)
    }

    public static func buildDemoAnalytics(
        window: TranscriptWindow,
        now: Date = Date()
    ) -> TranscriptAnalytics {
        let scale = window.hours / 5.0
        let geminiTotal = Int((840_000 * scale).rounded())
        let claudeTotal = Int((310_000 * scale).rounded())
        let grandTotal = geminiTotal + claudeTotal
        let denom = max(1.0, Double(grandTotal))

        return TranscriptAnalytics(
            window: window,
            totalTokens: grandTotal,
            totalTurns: max(4, Int((28 * scale).rounded())),
            burnRatePerHour: Double(grandTotal) / max(1.0, window.hours),
            models: [
                ModelTokenStat(
                    model: "Gemini 3.1 Pro (High)",
                    inputTokens: Int(Double(geminiTotal) * 0.14),
                    cacheReadTokens: Int(Double(geminiTotal) * 0.78),
                    outputTokens: Int(Double(geminiTotal) * 0.08),
                    totalTokens: geminiTotal,
                    turns: max(2, Int((19 * scale).rounded())),
                    burnRatePerHour: Double(geminiTotal) / max(1.0, window.hours),
                    share: Double(geminiTotal) / denom
                ),
                ModelTokenStat(
                    model: "Claude Sonnet 4.5",
                    inputTokens: Int(Double(claudeTotal) * 0.18),
                    cacheReadTokens: Int(Double(claudeTotal) * 0.72),
                    outputTokens: Int(Double(claudeTotal) * 0.10),
                    totalTokens: claudeTotal,
                    turns: max(2, Int((9 * scale).rounded())),
                    burnRatePerHour: Double(claudeTotal) / max(1.0, window.hours),
                    share: Double(claudeTotal) / denom
                )
            ],
            topConversations: [
                ConversationTokenStat(
                    conversationId: "demo-1",
                    title: "Refactor auth token cache",
                    primaryModel: "Gemini 3.1 Pro (High)",
                    totalTokens: Int(Double(grandTotal) * 0.56),
                    turns: 14,
                    share: 0.56
                ),
                ConversationTokenStat(
                    conversationId: "demo-2",
                    title: "Fix macOS CI workflow",
                    primaryModel: "Claude Sonnet 4.5",
                    totalTokens: Int(Double(grandTotal) * 0.29),
                    turns: 8,
                    share: 0.29
                ),
                ConversationTokenStat(
                    conversationId: "demo-3",
                    title: "Design unified panel icon",
                    primaryModel: "Gemini 3.1 Pro (High)",
                    totalTokens: Int(Double(grandTotal) * 0.15),
                    turns: 6,
                    share: 0.15
                )
            ],
            scannedAt: now
        )
    }

    private static func safeInt(_ value: Any?) -> Int {
        guard let value else { return 0 }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return 0 }
            let d = n.doubleValue
            return (d.isFinite && d > 0) ? Int(d.rounded()) : 0
        }
        if let i = value as? Int {
            return max(0, i)
        }
        if let d = value as? Double, d.isFinite, d > 0 {
            return Int(d.rounded())
        }
        return 0
    }
}
