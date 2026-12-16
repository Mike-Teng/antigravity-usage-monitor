import AppKit
import SwiftUI

private struct LaunchConfig {
    let intervalSeconds: TimeInterval
    let isDemo: Bool
    let agyPath: String?
    let onlyGeminiOverride: Bool?

    static func fromArguments(_ args: [String] = CommandLine.arguments) -> LaunchConfig {
        var interval: TimeInterval = 60
        var demo = false
        var agyPath: String?
        var onlyGemini: Bool?

        var idx = 1
        while idx < args.count {
            switch args[idx] {
            case "--demo":
                demo = true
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
            agyPath: agyPath,
            onlyGeminiOverride: onlyGemini
        )
    }
}

@main
struct AntigravityUsageApp: App {
    @StateObject private var viewModel: UsageViewModel

    init() {
        // Hide Dock icon when launched from terminal (Info.plist LSUIElement handles .app bundle)
        NSApplication.shared.setActivationPolicy(.accessory)

        let config = LaunchConfig.fromArguments()
        _viewModel = StateObject(
            wrappedValue: UsageViewModel(
                intervalSeconds: config.intervalSeconds,
                isDemo: config.isDemo,
                agyPath: config.agyPath,
                onlyGeminiOverride: config.onlyGeminiOverride
            )
        )
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(viewModel: viewModel)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                Text(viewModel.menuBarTitle)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
            }
        }
        .menuBarExtraStyle(.window)
    }
}
