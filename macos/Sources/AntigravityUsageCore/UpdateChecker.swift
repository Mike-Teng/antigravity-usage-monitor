import Foundation

public struct ReleaseUpdate: Sendable, Equatable {
    public let version: String
    public let url: URL

    public init(version: String, url: URL) {
        self.version = version
        self.url = url
    }
}

public enum UpdateChecker {
    public static func isNewerVersion(_ latest: String, than current: String) -> Bool {
        guard
            let latestParts = parseVersionSegments(latest),
            let currentParts = parseVersionSegments(current)
        else {
            return false
        }

        let maxCount = max(latestParts.count, currentParts.count)
        for idx in 0..<maxCount {
            let l = idx < latestParts.count ? latestParts[idx] : 0
            let c = idx < currentParts.count ? currentParts[idx] : 0
            if l != c {
                return l > c
            }
        }
        return false
    }

    public static func parseReleaseResponse(data: Data, currentVersion: String) -> ReleaseUpdate? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            (json["draft"] as? Bool) != true,
            (json["prerelease"] as? Bool) != true,
            let rawTag = json["tag_name"] as? String,
            let rawURL = json["html_url"] as? String,
            let url = URL(string: rawURL),
            url.scheme?.lowercased() == "https"
        else {
            return nil
        }

        let trimmedTag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isNewerVersion(trimmedTag, than: currentVersion) else {
            return nil
        }

        let normalizedVersion = stripLeadingV(trimmedTag)
        return ReleaseUpdate(version: normalizedVersion, url: url)
    }

    public static func fetchLatestRelease(
        repo: String = "Mike-Teng/antigravity-usage-monitor",
        currentVersion: String
    ) async -> ReleaseUpdate? {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("AntigravityUsageApp", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await session.data(for: request)
            guard
                let httpResponse = response as? HTTPURLResponse,
                httpResponse.statusCode == 200
            else {
                return nil
            }
            return parseReleaseResponse(data: data, currentVersion: currentVersion)
        } catch {
            return nil
        }
    }

    // MARK: - Helpers

    private static func stripLeadingV(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    private static func parseVersionSegments(_ raw: String) -> [Int]? {
        let normalized = stripLeadingV(raw)
        guard !normalized.isEmpty else { return nil }

        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }

        var result: [Int] = []
        result.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty else { return nil }
            for scalar in part.unicodeScalars {
                guard scalar.value >= 48 && scalar.value <= 57 else {
                    return nil
                }
            }
            guard let number = Int(part) else {
                return nil
            }
            result.append(number)
        }
        return result
    }
}
