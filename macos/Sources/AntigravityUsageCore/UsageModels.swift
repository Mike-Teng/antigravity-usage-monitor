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

    public func formatTooltip(
        timeZone: TimeZone = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        let percentages = String(
            format: "Remaining %.1f%% · Used %.1f%%",
            remainingPercent,
            usedPercent
        )
        guard let resetTime else {
            return percentages
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = "MMM d, HH:mm"
        return "Resets \(formatter.string(from: resetTime)) · \(percentages)"
    }
}

public struct ModelGroupUsage: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let description: String?
    public let buckets: [UsageBucket]

    public init(
        id: String,
        name: String,
        description: String? = nil,
        buckets: [UsageBucket]
    ) {
        self.id = id
        self.name = name
        self.description = description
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

    public var primaryGroup: ModelGroupUsage? {
        UsageParser.filterGroups(groups, onlyGemini: true).first ?? groups.first
    }

    public var menuBarTitle: String {
        guard isOK else { return "AGY !" }
        guard let group = primaryGroup else { return "AGY" }

        let fiveH = group.buckets.first { $0.label == "5h" }
        let weekly = group.buckets.first { $0.label == "Weekly" }

        switch (fiveH, weekly) {
        case let (f?, w?):
            return "\(Int(round(f.remainingPercent)))% · \(Int(round(w.remainingPercent)))%"
        case let (f?, nil):
            return "5h \(Int(round(f.remainingPercent)))%"
        case let (nil, w?):
            return "W \(Int(round(w.remainingPercent)))%"
        default:
            return "AGY"
        }
    }

    public var primarySeverity: UsageSeverity {
        guard isOK else { return .warn }
        let severities = primaryGroup?.buckets.map(\.severity) ?? []
        if severities.contains(.crit) { return .crit }
        if severities.contains(.warn) { return .warn }
        return .ok
    }
}
