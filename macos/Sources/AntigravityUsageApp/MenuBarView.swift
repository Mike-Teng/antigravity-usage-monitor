import AntigravityUsageCore
import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var viewModel: UsageViewModel

    @State private var isHoveringUpdate = false
    @State private var isHoveringStats = false
    @State private var isHoveringAlerts = false
    @State private var isHoveringFilter = false
    @State private var isHoveringRefresh = false
    @State private var isHoveringQuit = false

    private let cardBackground = Color(red: 24 / 255, green: 26 / 255, blue: 32 / 255)
    private let groupBackground = Color.white.opacity(0.05)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerView
            contentView
            if viewModel.runningTaskCount > 0 {
                RunningTasksSectionView(snapshot: viewModel.runningSessions)
            }
            if viewModel.showStats {
                TranscriptAnalyticsSectionView(viewModel: viewModel)
            }
            if viewModel.isStale {
                staleBannerView
            }
            footerView
        }
        .padding(12)
        .frame(width: 320)
        .background(cardBackground)
        .preferredColorScheme(.dark)
        .onAppear {
            viewModel.syncLaunchAtLoginStatus()
        }
    }

    private var headerView: some View {
        HStack(spacing: 5) {
            AntigravityLogoView()
                .frame(width: 16, height: 16)

            Text("Antigravity")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(Color(red: 243 / 255, green: 246 / 255, blue: 251 / 255))

            if viewModel.isDemo {
                Text("DEMO")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(red: 96 / 255, green: 165 / 255, blue: 250 / 255).opacity(0.22))
                    .foregroundColor(Color(red: 147 / 255, green: 197 / 255, blue: 253 / 255))
                    .clipShape(Capsule())
            }

            if let update = viewModel.availableUpdate {
                Button {
                    NSWorkspace.shared.open(update.url)
                } label: {
                    Text("v\(update.version) ↑")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255)
                                .opacity(isHoveringUpdate ? 0.34 : 0.20)
                        )
                        .foregroundColor(Color(red: 110 / 255, green: 231 / 255, blue: 183 / 255))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { isHoveringUpdate = $0 }
                .help("Update available: v\(update.version) — Click to download")
            }

            Spacer()

            Button(action: viewModel.toggleStats) {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(
                        viewModel.showStats
                            ? Color(red: 147 / 255, green: 197 / 255, blue: 253 / 255)
                            : (isHoveringStats ? .white : Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))
                    )
                    .frame(width: 22, height: 22)
                    .background(
                        viewModel.showStats
                            ? Color(red: 96 / 255, green: 165 / 255, blue: 250 / 255).opacity(0.24)
                            : Color.white.opacity(isHoveringStats ? 0.16 : 0.06)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                viewModel.showStats
                                    ? Color(red: 96 / 255, green: 165 / 255, blue: 250 / 255).opacity(0.45)
                                    : .clear,
                                lineWidth: 1
                            )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .onHover { isHoveringStats = $0 }
            .help("Toggle Local Token Analytics (burn rate & top conversations)")

            Button(action: viewModel.toggleAlerts) {
                Image(systemName: viewModel.alertsEnabled ? "bell.fill" : "bell.slash")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(
                        viewModel.alertsEnabled
                            ? (isHoveringAlerts ? .white : Color(red: 203 / 255, green: 213 / 255, blue: 225 / 255))
                            : (isHoveringAlerts
                                ? Color(red: 203 / 255, green: 213 / 255, blue: 225 / 255)
                                : Color(red: 107 / 255, green: 118 / 255, blue: 136 / 255))
                    )
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(isHoveringAlerts ? 0.16 : 0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .onHover { isHoveringAlerts = $0 }
            .help(viewModel.alertsEnabled ? "Low-quota alerts enabled (≤20%)" : "Low-quota alerts muted")

            Button(action: viewModel.toggleFilter) {
                Text(viewModel.onlyGemini ? "Gemini" : "All")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(
                        isHoveringFilter
                            ? .white
                            : Color(red: 203 / 255, green: 213 / 255, blue: 225 / 255)
                    )
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(isHoveringFilter ? 0.16 : 0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .onHover { isHoveringFilter = $0 }
            .help("Toggle: Gemini only / All models")

            Button(action: viewModel.refresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(
                        isHoveringRefresh && !viewModel.isLoading
                            ? .white
                            : Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255)
                    )
                    .opacity(viewModel.isLoading ? 0.45 : 1.0)
                    .rotationEffect(.degrees(viewModel.isLoading ? 180 : 0))
                    .animation(.easeInOut(duration: 0.35), value: viewModel.isLoading)
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(isHoveringRefresh && !viewModel.isLoading ? 0.16 : 0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .onHover { isHoveringRefresh = $0 }
            .disabled(viewModel.isLoading)
            .help(viewModel.isLoading ? "Refreshing…" : "Refresh now")
        }
    }

    @ViewBuilder
    private var contentView: some View {
        if let snapshot = viewModel.snapshot {
            if !snapshot.isOK {
                VStack(alignment: .leading, spacing: 4) {
                    Text(snapshot.error ?? "Failed to load usage")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 252 / 255, green: 165 / 255, blue: 165 / 255))
                    if let hint = snapshot.errorHint {
                        Text(hint)
                            .font(.system(size: 10))
                            .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(groupBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if viewModel.visibleGroups.isEmpty {
                Text("No Gemini model group found")
                    .font(.system(size: 11))
                    .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(9)
                    .background(groupBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                VStack(spacing: 8) {
                    ForEach(viewModel.visibleGroups) { group in
                        GroupCardView(group: group, now: viewModel.now)
                    }
                }
            }
        } else {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading usage…")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background(groupBackground)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var staleBannerView: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255))

            Text("Offline cache · \(viewModel.lastError ?? "Refresh failed")")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(Color(red: 253 / 255, green: 230 / 255, blue: 138 / 255))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255).opacity(0.12))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255).opacity(0.28), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .help(viewModel.lastErrorHint ?? viewModel.lastError ?? "Showing last cached usage data")
    }

    private var footerView: some View {
        HStack(spacing: 8) {
            Toggle(
                "Launch at Login",
                isOn: Binding(
                    get: { viewModel.launchAtLogin },
                    set: { viewModel.setLaunchAtLogin($0) }
                )
            )
            .toggleStyle(.checkbox)
            .font(.system(size: 10))
            .foregroundColor(Color(red: 139 / 255, green: 149 / 255, blue: 165 / 255))
            .disabled(!viewModel.isBundledApp)
            .help(
                viewModel.isBundledApp
                    ? "Start Antigravity Usage automatically when you log in"
                    : "Available when running from AntigravityUsage.app"
            )

            Spacer()

            Text(viewModel.lastUpdatedText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(Color(red: 107 / 255, green: 118 / 255, blue: 136 / 255))

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(
                isHoveringQuit
                    ? .white
                    : Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255)
            )
            .onHover { isHoveringQuit = $0 }
        }
        .padding(.top, 2)
    }
}

private struct GroupCardView: View {
    let group: ModelGroupUsage
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let description = group.description {
                HStack(spacing: 4) {
                    Text(group.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))

                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                        .foregroundColor(Color(red: 139 / 255, green: 149 / 255, blue: 165 / 255).opacity(0.85))
                }
                .help(description)
            } else {
                Text(group.name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))
            }

            ForEach(group.buckets) { bucket in
                BucketRowView(bucket: bucket, now: now)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.04))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct BucketRowView: View {
    let bucket: UsageBucket
    let now: Date

    private var tintColor: Color {
        switch bucket.severity {
        case .ok:
            return Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255)   // #34d399
        case .warn:
            return Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255)   // #fbbf24
        case .crit:
            return Color(red: 248 / 255, green: 113 / 255, blue: 113 / 255)  // #f87171
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(bucket.label)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(Color(red: 219 / 255, green: 227 / 255, blue: 238 / 255))
                .frame(width: 44, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.10))
                    Capsule()
                        .fill(tintColor)
                        .frame(
                            width: bucket.remainingFraction > 0
                                ? max(4, geo.size.width * bucket.remainingFraction)
                                : 0
                        )
                }
            }
            .frame(height: 7)

            Text(String(format: "%3.0f%%", bucket.remainingPercent))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(tintColor)
                .frame(width: 36, alignment: .trailing)

            Text(bucket.formatCountdown(now: now))
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(Color(red: 139 / 255, green: 149 / 255, blue: 165 / 255))
                .frame(width: 46, alignment: .trailing)
        }
        .help(bucket.formatTooltip())
    }
}

private struct RunningTasksSectionView: View {
    let snapshot: RunningSessionsSnapshot

    private let activeBlue = Color(red: 96 / 255, green: 165 / 255, blue: 250 / 255)
    private let okGreen = Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Circle()
                    .fill(okGreen)
                    .frame(width: 6, height: 6)
                Text(snapshot.count == 1 ? "1 Running Task" : "\(snapshot.count) Running Tasks")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(red: 147 / 255, green: 197 / 255, blue: 253 / 255))
                Spacer()
            }

            ForEach(Array(snapshot.sessions.prefix(4))) { session in
                HStack(spacing: 6) {
                    Text(session.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(Color(red: 226 / 255, green: 232 / 255, blue: 240 / 255))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                    Text(session.model)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(Color(red: 148 / 255, green: 163 / 255, blue: 184 / 255))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(activeBlue.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(activeBlue.opacity(0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct TranscriptAnalyticsSectionView: View {
    @ObservedObject var viewModel: UsageViewModel

    private let accentBlue = Color(red: 96 / 255, green: 165 / 255, blue: 250 / 255)
    private let warnAmber = Color(red: 251 / 255, green: 191 / 255, blue: 36 / 255)
    private let critRed = Color(red: 248 / 255, green: 113 / 255, blue: 113 / 255)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("Local Tokens")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))

                Spacer()

                ForEach(TranscriptWindow.allCases) { window in
                    let active = window == viewModel.selectedStatsWindow
                    Button(action: { viewModel.selectStatsWindow(window) }) {
                        Text(window.label)
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(
                                active
                                    ? Color(red: 147 / 255, green: 197 / 255, blue: 253 / 255)
                                    : Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255)
                            )
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(active ? accentBlue.opacity(0.24) : Color.white.opacity(0.06))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .stroke(active ? accentBlue.opacity(0.45) : .clear, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let data = viewModel.analytics {
                if data.totalTurns == 0 {
                    Text("No local transcripts in the last \(data.window.label)")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(red: 139 / 255, green: 149 / 255, blue: 165 / 255))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                        .background(Color.white.opacity(0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.white.opacity(0.06), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    modelsCard(data)
                    conversationsCard(data)

                    Text("Parsed from ~/.gemini/antigravity/brain")
                        .font(.system(size: 9.5))
                        .foregroundColor(Color(red: 107 / 255, green: 118 / 255, blue: 136 / 255))
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Scanning local transcripts…")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(red: 139 / 255, green: 149 / 255, blue: 165 / 255))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(Color.white.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.top, 2)
    }

    private func modelsCard(_ data: TranscriptAnalytics) -> some View {
        let headerSummary = "\(TranscriptAnalyzer.formatTokenCount(Double(data.totalTokens))) · \(TranscriptAnalyzer.formatBurnRate(data.burnRatePerHour))"
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Models (Burn Rate)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))
                Spacer()
                Text(headerSummary)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(accentBlue)
            }

            ForEach(Array(data.models.prefix(5))) { stat in
                modelStatRow(stat)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.04))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func modelStatRow(_ stat: ModelTokenStat) -> some View {
        let totalText = TranscriptAnalyzer.formatTokenCount(Double(stat.totalTokens))
        let rateText = TranscriptAnalyzer.formatBurnRate(stat.burnRatePerHour)
        let inText = TranscriptAnalyzer.formatTokenCount(Double(stat.inputTokens))
        let outText = TranscriptAnalyzer.formatTokenCount(Double(stat.outputTokens))
        let cacheText = TranscriptAnalyzer.formatTokenCount(Double(stat.cacheReadTokens))
        let detailText = "In \(inText) · Out \(outText) · Cache \(cacheText) · \(stat.turns)t"

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(stat.model)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Color(red: 219 / 255, green: 227 / 255, blue: 238 / 255))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                Text(totalText)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 243 / 255, green: 246 / 255, blue: 251 / 255))
                Text(rateText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(accentBlue)
            }

            shareBar(fraction: stat.share, color: accentBlue)

            Text(detailText)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundColor(Color(red: 139 / 255, green: 149 / 255, blue: 165 / 255))
                .lineLimit(1)
        }
    }

    private func conversationsCard(_ data: TranscriptAnalytics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Top Conversations")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))

            ForEach(data.topConversations) { conv in
                let pct = Int((conv.share * 100).rounded())
                let barColor: Color = conv.share >= 0.65 ? critRed : (conv.share >= 0.40 ? warnAmber : accentBlue)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(conv.title)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(red: 219 / 255, green: 227 / 255, blue: 238 / 255))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        Text("\(TranscriptAnalyzer.formatTokenCount(Double(conv.totalTokens))) (\(pct)%)")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundColor(Color(red: 243 / 255, green: 246 / 255, blue: 251 / 255))
                    }

                    shareBar(fraction: conv.share, color: barColor)

                    Text("\(conv.primaryModel) · \(conv.turns) turns")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(Color(red: 139 / 255, green: 149 / 255, blue: 165 / 255))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.04))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func shareBar(fraction: Double, color: Color) -> some View {
        let clamped = min(1.0, max(0.0, fraction))
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.10))
                Capsule()
                    .fill(color)
                    .frame(
                        width: clamped > 0 ? max(4, geo.size.width * clamped) : 0
                    )
            }
        }
        .frame(height: 4)
    }
}

private struct AntigravityLogoView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 34 / 255, green: 39 / 255, blue: 51 / 255),
                            Color(red: 24 / 255, green: 27 / 255, blue: 36 / 255),
                            Color(red: 17 / 255, green: 20 / 255, blue: 27 / 255)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
                )

            Path { path in
                path.move(to: CGPoint(x: 4.5, y: 11.5))
                path.addCurve(
                    to: CGPoint(x: 8.0, y: 4.5),
                    control1: CGPoint(x: 5.7, y: 8.8),
                    control2: CGPoint(x: 6.8, y: 4.5)
                )
                path.addCurve(
                    to: CGPoint(x: 11.5, y: 11.5),
                    control1: CGPoint(x: 9.2, y: 4.5),
                    control2: CGPoint(x: 10.3, y: 8.8)
                )
            }
            .stroke(
                Color(white: 0.94).opacity(0.95),
                style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round)
            )

            Circle()
                .fill(Color(red: 24 / 255, green: 27 / 255, blue: 36 / 255))
                .frame(width: 5.8, height: 5.8)
                .offset(x: 4.9, y: 4.9)

            Circle()
                .fill(Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255))
                .frame(width: 4.0, height: 4.0)
                .offset(x: 4.9, y: 4.9)
        }
    }
}
