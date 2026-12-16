import AntigravityUsageCore
import Combine
import Foundation
import ServiceManagement

@MainActor
final class UsageViewModel: ObservableObject {
    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var isLoading: Bool = false
    @Published var onlyGemini: Bool {
        didSet {
            UserDefaults.standard.set(onlyGemini, forKey: Self.onlyGeminiKey)
        }
    }
    @Published var launchAtLogin: Bool = false
    @Published private(set) var now: Date = Date()

    let isDemo: Bool
    let agyPath: String?
    let intervalSeconds: TimeInterval

    private static let onlyGeminiKey = "only_gemini"
    private var refreshTimer: AnyCancellable?
    private var countdownTimer: AnyCancellable?

    init(
        intervalSeconds: TimeInterval = 60,
        isDemo: Bool = false,
        agyPath: String? = nil,
        onlyGeminiOverride: Bool? = nil
    ) {
        self.intervalSeconds = max(15, intervalSeconds)
        self.isDemo = isDemo
        self.agyPath = agyPath

        if let override = onlyGeminiOverride {
            self.onlyGemini = override
        } else if UserDefaults.standard.object(forKey: Self.onlyGeminiKey) != nil {
            self.onlyGemini = UserDefaults.standard.bool(forKey: Self.onlyGeminiKey)
        } else {
            self.onlyGemini = true
        }

        if #available(macOS 13.0, *) {
            self.launchAtLogin = SMAppService.mainApp.status == .enabled
        }

        startTimers()
        refresh()
    }

    var visibleGroups: [ModelGroupUsage] {
        guard let snapshot, snapshot.isOK else { return [] }
        return UsageParser.filterGroups(snapshot.groups, onlyGemini: onlyGemini)
    }

    /// Compact summary shown directly in the macOS Menu Bar.
    var menuBarTitle: String {
        snapshot?.menuBarTitle ?? "AGY …"
    }

    var menuBarSeverity: UsageSeverity {
        snapshot?.primarySeverity ?? .ok
    }

    var isBundledApp: Bool {
        Bundle.main.bundlePath.hasSuffix(".app")
    }

    var lastUpdatedText: String {
        guard let fetchedAt = snapshot?.fetchedAt else { return "Loading…" }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return "Updated \(formatter.string(from: fetchedAt))"
    }

    func toggleFilter() {
        onlyGemini.toggle()
    }

    func syncLaunchAtLoginStatus() {
        guard isBundledApp, #available(macOS 13.0, *) else {
            launchAtLogin = false
            return
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard isBundledApp, #available(macOS 13.0, *) else {
            launchAtLogin = false
            return
        }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    func refresh() {
        guard !isLoading else { return }
        isLoading = true

        let demo = isDemo
        let binaryPath = agyPath

        Task.detached(priority: .utility) {
            let result = demo
                ? UsageParser.buildDemoSnapshot()
                : UsageParser.fetchUsage(agyPath: binaryPath)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.snapshot = result
                self.now = Date()
                self.isLoading = false
            }
        }
    }

    private func startTimers() {
        refreshTimer = Timer.publish(every: intervalSeconds, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refresh()
            }

        countdownTimer = Timer.publish(every: 30, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] date in
                self?.now = date
            }
    }
}
