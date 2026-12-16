import Foundation

public enum UsageSeverity: Sendable, Equatable {
    case ok
    case warn
    case crit
}

public struct UsageBucket: Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let remainingFraction: Double
    public let resetTime: Date?

    public init(
        id: String,
        label: String,
        remainingFraction: Double,
        resetTime: Date? = nil
    ) {
        self.id = id
        self.label = label
        self.remainingFraction = min(1.0, max(0.0, remainingFraction))
        self.resetTime = resetTime
    }

    public var usedFraction: Double {
        min(1.0, max(0.0, 1.0 - remainingFraction))
    }

    public var remainingPercent: Double {
        remainingFraction * 100.0
    }

    public var usedPercent: Double {
        usedFraction * 100.0
    }

    public var severity: UsageSeverity {
        if usedFraction >= 0.85 {
            return .crit
        }
        if usedFraction >= 0.60 {
            return .warn
        }
        return .ok
    }

    public func formatCountdown(now: Date = Date()) -> String {
        guard let resetTime else {
            return "--"
        }
        let deltaSeconds = Int(resetTime.timeIntervalSince(now))
        if deltaSeconds <= 0 {
            return "Soon"
        }
        let totalMinutes = deltaSeconds / 60
        let totalHours = totalMinutes / 60
        let minutes = totalMinutes % 60
        let days = totalHours / 24
        let hours = totalHours % 24

        if days > 0 {
            return "\(days)d\(hours)h"
        }
        if hours > 0 {
            return String(format: "%dh%02dm", hours, minutes)
        }
        return "\(max(1, minutes))m"
    }
}

public struct ModelGroupUsage: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let buckets: [UsageBucket]

    public init(id: String, name: String, buckets: [UsageBucket]) {
        self.id = id
        self.name = name
        self.buckets = buckets
    }
}

public struct UsageSnapshot: Sendable, Equatable {
    public let groups: [ModelGroupUsage]
    public let fetchedAt: Date
    public let error: String?
    public let errorHint: String?
    public let isDemo: Bool

    public init(
        groups: [ModelGroupUsage] = [],
        fetchedAt: Date = Date(),
        error: String? = nil,
        errorHint: String? = nil,
        isDemo: Bool = false
    ) {
        self.groups = groups
        self.fetchedAt = fetchedAt
        self.error = error
        self.errorHint = errorHint
        self.isDemo = isDemo
    }

    public var isOK: Bool {
        error == nil
    }
}
