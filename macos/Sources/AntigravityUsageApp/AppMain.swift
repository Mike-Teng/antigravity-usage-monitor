import AntigravityUsageCore
import AppKit
import SwiftUI

private struct LaunchConfig {
    let intervalSeconds: TimeInterval
    let isDemo: Bool
    let demoRunningTasks: Int
    let isCheck: Bool
    let agyPath: String?
    let onlyGeminiOverride: Bool?

    static func fromArguments(_ args: [String] = CommandLine.arguments) -> LaunchConfig {
        var interval: TimeInterval = 60
        var demo = false
        var demoTasks = 0
        var check = false
        var agyPath: String?
        var onlyGemini: Bool?

        var idx = 1
        while idx < args.count {
            switch args[idx] {
            case "--demo":
                demo = true
            case "--demo-tasks":
                if idx + 1 < args.count, let value = Int(args[idx + 1]) {
                    demoTasks = max(0, value)
                    idx += 1
                }
            case "--check":
                check = true
            case "--only-gemini":
                onlyGemini = true
            case "--all-models":
                onlyGemini = false
            case "--interval":
                if idx + 1 < args.count, let value = Double(args[idx + 1]) {
                    interval = max(15, value)
                    idx += 1
                }
            case "--agy-path":
                if idx + 1 < args.count {
                    agyPath = args[idx + 1]
                    idx += 1
                }
            default:
                break
            }
            idx += 1
        }

        return LaunchConfig(
            intervalSeconds: interval,
            isDemo: demo,
            demoRunningTasks: demoTasks,
            isCheck: check,
            agyPath: agyPath,
            onlyGeminiOverride: onlyGemini
        )
    }
}

private enum MenuBarStatusIcon {
    private static let okImage = renderIdleImage(for: .ok)
    private static let warnImage = renderIdleImage(for: .warn)
    private static let critImage = renderIdleImage(for: .crit)
    private static var badgeCache: [String: NSImage] = [:]

    static func image(for severity: UsageSeverity, runningCount: Int = 0) -> NSImage {
        if runningCount > 0 {
            let badgeText = TranscriptAnalyzer.formatTaskBadgeText(runningCount)
            let key = "\(severity)-\(badgeText)"
            if let cached = badgeCache[key] {
                return cached
            }
            let rendered = renderTaskBadgeImage(text: badgeText, severity: severity)
            badgeCache[key] = rendered
            return rendered
        }
        switch severity {
        case .ok: return okImage
        case .warn: return warnImage
        case .crit: return critImage
        }
    }

    private static func borderColor(for severity: UsageSeverity) -> NSColor {
        switch severity {
        case .ok:
            return NSColor(srgbRed: 52 / 255, green: 211 / 255, blue: 153 / 255, alpha: 1.0)
        case .warn:
            return NSColor(srgbRed: 251 / 255, green: 191 / 255, blue: 36 / 255, alpha: 1.0)
        case .crit:
            return NSColor(srgbRed: 248 / 255, green: 113 / 255, blue: 113 / 255, alpha: 1.0)
        }
    }

    private static func renderTaskBadgeImage(text: String, severity: UsageSeverity) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            let bgRect = NSRect(x: 1, y: 1, width: 14, height: 14)
            let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 3.8, yRadius: 3.8)
            NSColor(srgbRed: 22 / 255, green: 36 / 255, blue: 61 / 255, alpha: 1.0).setFill()
            bgPath.fill()

            borderColor(for: severity).setStroke()
            bgPath.lineWidth = 1.3
            bgPath.stroke()

            let fontSize: CGFloat = text.count > 1 ? 8.5 : 10.5
            let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor(srgbRed: 248 / 255, green: 250 / 255, blue: 252 / 255, alpha: 1.0)
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let textSize = attrStr.size()
            let drawOrigin = NSPoint(
                x: bgRect.midX - textSize.width / 2.0,
                y: bgRect.midY - font.capHeight / 2.0 + font.descender
            )
            attrStr.draw(at: drawOrigin)
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func renderIdleImage(for severity: UsageSeverity) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            // Dark rounded squircle badge so the icon stays legible on both light & dark menu bars
            let bgRect = NSRect(x: 1, y: 1, width: 14, height: 14)
            let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 3.8, yRadius: 3.8)
            NSColor(srgbRed: 24 / 255, green: 27 / 255, blue: 36 / 255, alpha: 1.0).setFill()
            bgPath.fill()

            NSColor(white: 1.0, alpha: 0.22).setStroke()
            bgPath.lineWidth = 0.8
            bgPath.stroke()

            // Mini Antigravity arch
            let arch = NSBezierPath()
            arch.move(to: NSPoint(x: 4.5, y: 4.5))
            arch.curve(
                to: NSPoint(x: 8.0, y: 11.5),
                controlPoint1: NSPoint(x: 5.7, y: 7.2),
                controlPoint2: NSPoint(x: 6.8, y: 11.5)
            )
            arch.curve(
                to: NSPoint(x: 11.5, y: 4.5),
                controlPoint1: NSPoint(x: 9.2, y: 11.5),
                controlPoint2: NSPoint(x: 10.3, y: 7.2)
            )
            arch.lineWidth = 1.9
            arch.lineCapStyle = .round
            arch.lineJoinStyle = .round
            NSColor(white: 0.94, alpha: 0.95).setStroke()
            arch.stroke()

            // Vivid colored status dot at bottom-right
            let dotColor: NSColor
            switch severity {
            case .ok:
                dotColor = NSColor(srgbRed: 52 / 255, green: 211 / 255, blue: 153 / 255, alpha: 1.0)
            case .warn:
                dotColor = NSColor(srgbRed: 251 / 255, green: 191 / 255, blue: 36 / 255, alpha: 1.0)
            case .crit:
                dotColor = NSColor(srgbRed: 248 / 255, green: 113 / 255, blue: 113 / 255, alpha: 1.0)
            }

            let dotOutline = NSBezierPath(ovalIn: NSRect(x: 10.0, y: 0.2, width: 5.8, height: 5.8))
            NSColor(srgbRed: 24 / 255, green: 27 / 255, blue: 36 / 255, alpha: 1.0).setFill()
            dotOutline.fill()

            let dotRect = NSRect(x: 10.9, y: 1.1, width: 4.0, height: 4.0)
            let dotPath = NSBezierPath(ovalIn: dotRect)
            dotColor.setFill()
            dotPath.fill()

            return true
        }
        image.isTemplate = false
        return image
    }
}

private func runCheckAndExit(config: LaunchConfig) -> Never {
    let snapshot = config.isDemo
        ? UsageParser.buildDemoSnapshot()
        : UsageParser.fetchUsage(agyPath: config.agyPath)

    let severityLabel: String
    switch snapshot.primarySeverity {
    case .ok: severityLabel = "ok"
    case .warn: severityLabel = "warn"
    case .crit: severityLabel = "crit"
    }

    print("title: \(snapshot.menuBarTitle)")
    print("severity: \(severityLabel)")

    if snapshot.isOK {
        let now = snapshot.fetchedAt
        for group in snapshot.groups {
            let bucketSummary = group.buckets.map { bucket in
                let pct = Int(round(bucket.remainingPercent))
                let reset = bucket.formatCountdown(now: now)
                return "\(bucket.label)=\(pct)%(\(reset))"
            }.joined(separator: ", ")
            print("group[\(group.name)]: \(bucketSummary)")
        }
        exit(0)
    } else {
        print("error: \(snapshot.error ?? "Unknown error")")
        if let hint = snapshot.errorHint {
            print("hint: \(hint)")
        }
        exit(1)
    }
}

@main
struct AntigravityUsageApp: App {
    @StateObject private var viewModel: UsageViewModel

    init() {
        let config = LaunchConfig.fromArguments()
        if config.isCheck {
            runCheckAndExit(config: config)
        }

        // Hide Dock icon when launched from terminal (Info.plist LSUIElement handles .app bundle)
        NSApplication.shared.setActivationPolicy(.accessory)

        _viewModel = StateObject(
            wrappedValue: UsageViewModel(
                intervalSeconds: config.intervalSeconds,
                isDemo: config.isDemo,
                demoRunningTasks: config.demoRunningTasks,
                agyPath: config.agyPath,
                onlyGeminiOverride: config.onlyGeminiOverride
            )
        )
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(viewModel: viewModel)
        } label: {
            HStack(spacing: 5) {
                Image(nsImage: MenuBarStatusIcon.image(for: viewModel.menuBarSeverity, runningCount: viewModel.runningTaskCount))
                Text(viewModel.menuBarTitle)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }
}
