import AntigravityUsageCore
import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var viewModel: UsageViewModel

    @State private var isHoveringUpdate = false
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

private struct AntigravityLogoView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 34 / 255, green: 39 / 255, blue: 51 / 255),
                            Color(red: 17 / 255, green: 20 / 255, blue: 27 / 255)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
                )

            Circle()
                .trim(from: 0, to: 0.76)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(red: 52 / 255, green: 211 / 255, blue: 153 / 255),
                            Color(red: 34 / 255, green: 211 / 255, blue: 238 / 255),
                            Color(red: 49 / 255, green: 134 / 255, blue: 255 / 255)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(2.5)

            Path { path in
                path.move(to: CGPoint(x: 5.0, y: 11.2))
                path.addCurve(
                    to: CGPoint(x: 8.0, y: 4.8),
                    control1: CGPoint(x: 6.0, y: 8.8),
                    control2: CGPoint(x: 7.0, y: 4.8)
                )
                path.addCurve(
                    to: CGPoint(x: 11.0, y: 11.2),
                    control1: CGPoint(x: 9.0, y: 4.8),
                    control2: CGPoint(x: 10.0, y: 8.8)
                )
            }
            .stroke(
                LinearGradient(
                    colors: [
                        Color(red: 49 / 255, green: 134 / 255, blue: 255 / 255),
                        Color(red: 0 / 255, green: 185 / 255, blue: 92 / 255),
                        Color(red: 255 / 255, green: 228 / 255, blue: 50 / 255),
                        Color(red: 252 / 255, green: 65 / 255, blue: 61 / 255)
                    ],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                ),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            )
        }
    }
}
