import Foundation

public enum UsageParser {
    public static func findAgyBinary() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path

        var candidates: [String] = []
        var seen = Set<String>()

        func appendCandidate(_ path: String) {
            let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else {
                return
            }
            candidates.append(trimmed)
        }

        appendCandidate("\(home)/.local/bin/agy")
        appendCandidate("/opt/homebrew/bin/agy")
        appendCandidate("/usr/local/bin/agy")

        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                appendCandidate("\(dir)/agy")
            }
        }

        for path in candidates {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    public static func filterGroups(
        _ groups: [ModelGroupUsage],
        onlyGemini: Bool,
        keyword: String? = nil
    ) -> [ModelGroupUsage] {
        guard onlyGemini || (keyword != nil && !(keyword?.isEmpty ?? true)) else {
            return groups
        }
        let needle = (keyword ?? "gemini").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return groups.filter {
            $0.id.lowercased().contains(needle) || $0.name.lowercased().contains(needle)
        }
    }

    public static func parsePayload(data: Data, fetchedAt: Date = Date()) -> UsageSnapshot {
        if let payload = decodeJSONObject(from: data) {
            return parsePayload(dictionary: payload, fetchedAt: fetchedAt)
        }

        if
            let rawText = String(data: data, encoding: .utf8),
            let firstBrace = rawText.firstIndex(of: "{"),
            let lastBrace = rawText.lastIndex(of: "}"),
            firstBrace <= lastBrace
        {
            let slice = String(rawText[firstBrace...lastBrace])
            if let payload = decodeJSONObject(from: Data(slice.utf8)) {
                return parsePayload(dictionary: payload, fetchedAt: fetchedAt)
            }
        }

        return UsageSnapshot(
            fetchedAt: fetchedAt,
            error: "Failed to parse JSON from agy",
            errorHint: "Run `agy usage --json` in Terminal to inspect output"
        )
    }

    private static func decodeJSONObject(from data: Data) -> [String: Any]? {
        guard
            let jsonObject = try? JSONSerialization.jsonObject(with: data),
            let payload = jsonObject as? [String: Any]
        else {
            return nil
        }
        return payload
    }

    public static func parsePayload(dictionary payload: [String: Any], fetchedAt: Date = Date()) -> UsageSnapshot {
        if let topStatus = payload["status"] as? String {
            let upper = topStatus.uppercased()
            if !upper.isEmpty && upper != "SUCCESS" {
                let msg = (payload["error"] as? String)
                    ?? (payload["message"] as? String)
                    ?? "agy returned status: \(upper)"
                return UsageSnapshot(
                    fetchedAt: fetchedAt,
                    error: msg,
                    errorHint: "Run `agy login` in Terminal to sign in with your Google account"
                )
            }
        }

        let dataDict: [String: Any]
        if let command = payload["command"] as? [String: Any] {
            if let status = command["status"] as? String {
                let upper = status.uppercased()
                if !upper.isEmpty && upper != "SUCCESS" {
                    let msg = (command["error"] as? String)
                        ?? (command["message"] as? String)
                        ?? "agy returned status: \(upper)"
                    return UsageSnapshot(
                        fetchedAt: fetchedAt,
                        error: msg,
                        errorHint: "Run `agy login` in Terminal to sign in with your Google account"
                    )
                }
            }
            dataDict = (command["data"] as? [String: Any]) ?? [:]
        } else if let nested = payload["data"] as? [String: Any] {
            dataDict = nested
        } else {
            dataDict = payload
        }

        guard let rawGroups = dataDict["groups"] as? [[String: Any]] else {
            return UsageSnapshot(
                fetchedAt: fetchedAt,
                error: "No usage groups found in output",
                errorHint: "Run `agy usage --json` to verify CLI version (>= 1.5.22)"
            )
        }

        var groups: [ModelGroupUsage] = []
        for rawGroup in rawGroups {
            let groupId = (rawGroup["id"] as? String) ?? (rawGroup["name"] as? String) ?? "default"
            let name = (rawGroup["name"] as? String) ?? groupId
            let rawDescription = (rawGroup["description"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let description = (rawDescription?.isEmpty == false) ? rawDescription : nil
            guard let rawBuckets = rawGroup["buckets"] as? [[String: Any]] else {
                continue
            }

            var parsedBuckets: [(Int, UsageBucket)] = []
            for rawBucket in rawBuckets {
                guard let remaining = extractRemainingFraction(rawBucket) else {
                    continue
                }
                let bid = (rawBucket["id"] as? String) ?? ""
                let ltype = (rawBucket["window"] as? String)
                    ?? (rawBucket["limit_type"] as? String)
                    ?? (rawBucket["limitType"] as? String)
                    ?? (rawBucket["name"] as? String)
                    ?? ""
                let (label, order) = normalizeBucketLabel(bucketId: bid, limitType: ltype)
                let resetRaw = (rawBucket["reset_time"] as? String)
                    ?? (rawBucket["resetTime"] as? String)
                    ?? (rawBucket["reset_at"] as? String)
                let resetDate = parseISODate(resetRaw)

                parsedBuckets.append(
                    (
                        order,
                        UsageBucket(
                            id: bid.isEmpty ? label.lowercased() : bid,
                            label: label,
                            remainingFraction: remaining,
                            resetTime: resetDate
                        )
                    )
                )
            }

            parsedBuckets.sort { $0.0 < $1.0 }
            if !parsedBuckets.isEmpty {
                groups.append(
                    ModelGroupUsage(
                        id: groupId,
                        name: name,
                        description: description,
                        buckets: parsedBuckets.map { $0.1 }
                    )
                )
            }
        }

        if groups.isEmpty {
            return UsageSnapshot(
                fetchedAt: fetchedAt,
                error: "No quota data returned for this account",
                errorHint: "Note: Quota lookup is unavailable when using a raw API key"
            )
        }

        return UsageSnapshot(groups: groups, fetchedAt: fetchedAt)
    }

    public static func fetchUsage(agyPath: String? = nil, timeoutSeconds: TimeInterval = 15) -> UsageSnapshot {
        let now = Date()
        guard let binary = agyPath ?? findAgyBinary() else {
            return UsageSnapshot(
                fetchedAt: now,
                error: "agy CLI not found",
                errorHint: "Install: curl -fsSL https://antigravity.google/cli/install.sh | bash"
            )
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["usage", "--json"]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let doneSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            doneSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            return UsageSnapshot(
                fetchedAt: now,
                error: "Failed to launch agy: \(error.localizedDescription)",
                errorHint: "Check that \(binary) is executable"
            )
        }

        let ioGroup = DispatchGroup()
        let pipeBuffer = PipeOutputBuffer()

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            pipeBuffer.setStdout(data)
            ioGroup.leave()
        }

        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            pipeBuffer.setStderr(data)
            ioGroup.leave()
        }

        if doneSemaphore.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            process.terminate()
            _ = ioGroup.wait(timeout: .now() + 1)
            return UsageSnapshot(
                fetchedAt: now,
                error: "Request timed out (>\(Int(timeoutSeconds))s)",
                errorHint: "Check your network connection and refresh"
            )
        }

        _ = ioGroup.wait(timeout: .now() + 2)
        let (stdoutData, stderrData) = pipeBuffer.snapshot()
        let stdoutText = String(data: stdoutData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let stderrText = String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if process.terminationStatus != 0 && stdoutText.isEmpty {
            let shortErr = stderrText.split(separator: "\n").last.map(String.init)
                ?? "Exit code \(process.terminationStatus)"
            return UsageSnapshot(
                fetchedAt: now,
                error: shortErr,
                errorHint: "Run `agy login` in Terminal to sign in first"
            )
        }

        return parsePayload(data: Data(stdoutText.utf8), fetchedAt: now)
    }

    public static func buildDemoSnapshot(now: Date = Date()) -> UsageSnapshot {
        UsageSnapshot(
            groups: [
                ModelGroupUsage(
                    id: "gemini",
                    name: "Gemini Models",
                    description: "Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Hydrogen",
                    buckets: [
                        UsageBucket(
                            id: "5h",
                            label: "5h",
                            remainingFraction: 0.68,
                            resetTime: now.addingTimeInterval(2 * 3600 + 18 * 60)
                        ),
                        UsageBucket(
                            id: "7d",
                            label: "Weekly",
                            remainingFraction: 0.84,
                            resetTime: now.addingTimeInterval((3 * 24 + 11) * 3600)
                        )
                    ]
                ),
                ModelGroupUsage(
                    id: "claude_gpt",
                    name: "Claude and GPT models",
                    description: "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5",
                    buckets: [
                        UsageBucket(
                            id: "3p-5h",
                            label: "5h",
                            remainingFraction: 0.84,
                            resetTime: now.addingTimeInterval(3 * 3600 + 42 * 60)
                        ),
                        UsageBucket(
                            id: "3p-weekly",
                            label: "Weekly",
                            remainingFraction: 0.91,
                            resetTime: now.addingTimeInterval((5 * 24 + 19) * 3600)
                        )
                    ]
                )
            ],
            fetchedAt: now,
            isDemo: true
        )
    }

    // MARK: - Helpers

    private static func normalizeBucketLabel(bucketId: String, limitType: String) -> (String, Int) {
        let key = "\(bucketId) \(limitType)".lowercased()
        if key.contains("5h") || key.contains("5_h") || key.contains("5-h") || key.contains("session") {
            return ("5h", 0)
        }
        if key.contains("7d") || key.contains("week") {
            return ("Weekly", 1)
        }
        if key.contains("24h") || key.contains("1d") || key.contains("day") || key.contains("daily") {
            return ("Daily", 2)
        }
        let fallback = !bucketId.isEmpty ? bucketId : (!limitType.isEmpty ? limitType : "Quota")
        return (fallback, 9)
    }

    private static func extractRemainingFraction(_ raw: [String: Any]) -> Double? {
        if let v = toDouble(raw["remaining_fraction"]) ?? toDouble(raw["remainingFraction"]) {
            return min(1.0, max(0.0, v))
        }
        if let v = toDouble(raw["remaining_percent"]) {
            return min(1.0, max(0.0, v / 100.0))
        }
        if let v = toDouble(raw["used_fraction"]) {
            return min(1.0, max(0.0, 1.0 - v))
        }
        if let v = toDouble(raw["used_percent"]) {
            return min(1.0, max(0.0, 1.0 - v / 100.0))
        }
        return nil
    }

    private static func toDouble(_ value: Any?) -> Double? {
        guard let value else { return nil }
        if type(of: value) == Bool.self { return nil }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        return nil
    }

    private static func parseISODate(_ value: String?) -> Date? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: raw) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }
}

private final class PipeOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var stdoutData = Data()
    private var stderrData = Data()

    func setStdout(_ data: Data) {
        lock.lock()
        stdoutData = data
        lock.unlock()
    }

    func setStderr(_ data: Data) {
        lock.lock()
        stderrData = data
        lock.unlock()
    }

    func snapshot() -> (Data, Data) {
        lock.lock()
        defer { lock.unlock() }
        return (stdoutData, stderrData)
    }
}
