import AntigravityUsageCore
import AppKit
import SwiftUI

struct MenuBarView: View {
    @ObservedObject var viewModel: UsageViewModel

    private let cardBackground = Color(red: 24 / 255, green: 26 / 255, blue: 32 / 255)
    private let groupBackground = Color.white.opacity(0.05)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerView
            contentView
            footerView
        }
        .padding(12)
        .frame(width: 320)
        .background(cardBackground)
        .preferredColorScheme(.dark)
    }

    private var headerView: some View {
        HStack(spacing: 6) {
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

            Spacer()

            Button(action: viewModel.toggleFilter) {
                Text(viewModel.onlyGemini ? "Gemini" : "All")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color(red: 203 / 255, green: 213 / 255, blue: 225 / 255))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Toggle: Gemini only / All models")

            Button(action: viewModel.refresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isLoading)
            .help("Refresh now")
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

            Spacer()

            Text(viewModel.lastUpdatedText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(Color(red: 107 / 255, green: 118 / 255, blue: 136 / 255))

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))
        }
        .padding(.top, 2)
    }
}

private struct GroupCardView: View {
    let group: ModelGroupUsage
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(group.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(red: 154 / 255, green: 164 / 255, blue: 178 / 255))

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
                        .frame(width: max(4, geo.size.width * bucket.remainingFraction))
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
                .help(
                    String(
                        format: "Remaining %.1f%% · Used %.1f%%",
                        bucket.remainingPercent,
                        bucket.usedPercent
                    )
                )
        }
    }
}
