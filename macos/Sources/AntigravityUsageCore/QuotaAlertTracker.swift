import Foundation

public struct QuotaAlertEvent: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case lowQuota
        case recovered
    }

    public let key: String
    public let groupName: String
    public let bucketLabel: String
    public let remainingPercent: Double
    public let kind: Kind

    public init(
        key: String,
        groupName: String,
        bucketLabel: String,
        remainingPercent: Double,
        kind: Kind
    ) {
        self.key = key
        self.groupName = groupName
        self.bucketLabel = bucketLabel
        self.remainingPercent = remainingPercent
        self.kind = kind
    }
}

public struct QuotaAlertTracker: Sendable {
    private enum BucketAlertState: Sendable, Equatable {
        case normal
        case alertedLow
        case rearmedWaitingRecovery
    }

    public let lowThreshold: Double
    public let rearmThreshold: Double
    public let recoveryThreshold: Double

    private var states: [String: BucketAlertState] = [:]

    public init(
        lowThreshold: Double = 0.20,
        rearmThreshold: Double = 0.30,
        recoveryThreshold: Double = 0.95
    ) {
        self.lowThreshold = lowThreshold
        self.rearmThreshold = rearmThreshold
        self.recoveryThreshold = recoveryThreshold
    }

    public mutating func reset() {
        states.removeAll()
    }

    public mutating func evaluate(_ snapshot: UsageSnapshot) -> [QuotaAlertEvent] {
        guard snapshot.isOK else { return [] }

        var events: [QuotaAlertEvent] = []

        for group in snapshot.groups {
            for bucket in group.buckets {
                let key = "\(group.id):\(bucket.id)"
                let remaining = bucket.remainingFraction
                let currentState = states[key] ?? .normal

                switch currentState {
                case .normal:
                    if remaining <= lowThreshold {
                        states[key] = .alertedLow
                        events.append(
                            QuotaAlertEvent(
                                key: key,
                                groupName: group.name,
                                bucketLabel: bucket.label,
                                remainingPercent: bucket.remainingPercent,
                                kind: .lowQuota
                            )
                        )
                    }

                case .alertedLow:
                    if remaining >= recoveryThreshold {
                        states[key] = .normal
                        events.append(
                            QuotaAlertEvent(
                                key: key,
                                groupName: group.name,
                                bucketLabel: bucket.label,
                                remainingPercent: bucket.remainingPercent,
                                kind: .recovered
                            )
                        )
                    } else if remaining > rearmThreshold {
                        states[key] = .rearmedWaitingRecovery
                    }

                case .rearmedWaitingRecovery:
                    if remaining <= lowThreshold {
                        states[key] = .alertedLow
                        events.append(
                            QuotaAlertEvent(
                                key: key,
                                groupName: group.name,
                                bucketLabel: bucket.label,
                                remainingPercent: bucket.remainingPercent,
                                kind: .lowQuota
                            )
                        )
                    } else if remaining >= recoveryThreshold {
                        states[key] = .normal
                        events.append(
                            QuotaAlertEvent(
                                key: key,
                                groupName: group.name,
                                bucketLabel: bucket.label,
                                remainingPercent: bucket.remainingPercent,
                                kind: .recovered
                            )
                        )
                    }
                }
            }
        }

        return events
    }
}
