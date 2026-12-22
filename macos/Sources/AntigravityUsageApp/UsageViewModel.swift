import AntigravityUsageCore
import Combine
import Foundation
import ServiceManagement
import UserNotifications

@MainActor
final class UsageViewModel: ObservableObject {
    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isStale: Bool = false
    @Published private(set) var lastError: String? = nil
    @Published private(set) var lastErrorHint: String? = nil
    @Published private(set) var availableUpdate: ReleaseUpdate? = nil
    @Published var onlyGemini: Bool {
        didSet {
            UserDefaults.standard.set(onlyGemini, forKey: Self.onlyGeminiKey)
        }
    }
    @Published var alertsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(alertsEnabled, forKey: Self.alertsEnabledKey)
            if alertsEnabled {
                requestNotificationPermissionIfSafe()
            }
        }
    }
    @Published var launchAtLogin: Bool = false
    @Published var showStats: Bool = false
    @Published var selectedStatsWindow: TranscriptWindow {
        didSet {
            UserDefaults.standard.set(selectedStatsWindow.rawValue, forKey: Self.statsWindowKey)
        }
    }
    @Published private(set) var analytics: TranscriptAnalytics? = nil
    @Published private(set) var isLoadingAnalytics: Bool = false
    @Published private(set) var runningSessions: RunningSessionsSnapshot = RunningSessionsSnapshot(sessions: [])
    @Published private(set) var isLoadingRunningSessions: Bool = false
    @Published private(set) var now: Date = Date()

    let isDemo: Bool
    let demoRunningTasks: Int
    let agyPath: String?
    let intervalSeconds: TimeInterval

    private static let onlyGeminiKey = "only_gemini"
    private static let alertsEnabledKey = "alerts_enabled"
    private static let statsWindowKey = "stats_window_hours"
    private static let lastUpdateCheckKey = "last_update_check_timestamp"
    private static let updateCheckInterval: TimeInterval = 24 * 60 * 60

    private var lastGoodSnapshot: UsageSnapshot?
    private var alertTracker = QuotaAlertTracker()
    private var isCheckingUpdates: Bool = false
    private var refreshTimer: AnyCancellable?
    private var runningTimer: AnyCancellable?
    private var countdownTimer: AnyCancellable?

    init(
        intervalSeconds: TimeInterval = 60,
        isDemo: Bool = false,
        demoRunningTasks: Int = 0,
        agyPath: String? = nil,
        onlyGeminiOverride: Bool? = nil
    ) {
        self.intervalSeconds = max(15, intervalSeconds)
        self.isDemo = isDemo
        self.demoRunningTasks = max(0, demoRunningTasks)
        self.agyPath = agyPath

        if let override = onlyGeminiOverride {
            self.onlyGemini = override
        } else if UserDefaults.standard.object(forKey: Self.onlyGeminiKey) != nil {
            self.onlyGemini = UserDefaults.standard.bool(forKey: Self.onlyGeminiKey)
        } else {
            self.onlyGemini = true
        }

        if UserDefaults.standard.object(forKey: Self.alertsEnabledKey) != nil {
            self.alertsEnabled = UserDefaults.standard.bool(forKey: Self.alertsEnabledKey)
        } else {
            self.alertsEnabled = true
        }

        let storedWindowRaw = UserDefaults.standard.integer(forKey: Self.statsWindowKey)
        self.selectedStatsWindow = TranscriptWindow(rawValue: storedWindowRaw) ?? .fiveHours

        if #available(macOS 13.0, *) {
            self.launchAtLogin = SMAppService.mainApp.status == .enabled
        }

        if alertsEnabled {
            requestNotificationPermissionIfSafe()
        }

        startTimers()
        refresh()
        refreshRunningSessions()
        checkForUpdatesIfNeeded()
    }

    var runningTaskCount: Int {
        runningSessions.count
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
        let base = snapshot?.primarySeverity ?? .ok
        if isStale {
            return base == .crit ? .crit : .warn
        }
        return base
    }

    var isBundledApp: Bool {
        Bundle.main.bundlePath.hasSuffix(".app")
    }

    private var canUseUserNotifications: Bool {
        isBundledApp && !isDemo && Bundle.main.bundleIdentifier != nil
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

    func toggleAlerts() {
        alertsEnabled.toggle()
    }

    func toggleStats() {
        showStats.toggle()
        if showStats {
            refreshAnalytics()
        }
    }

    func selectStatsWindow(_ window: TranscriptWindow) {
        guard selectedStatsWindow != window else { return }
        selectedStatsWindow = window
        refreshAnalytics()
    }

    func refreshAnalytics() {
        guard !isLoadingAnalytics else { return }
        isLoadingAnalytics = true
        let demo = isDemo
        let window = selectedStatsWindow

        Task.detached(priority: .utility) {
            let result = demo
                ? TranscriptAnalyzer.buildDemoAnalytics(window: window)
                : TranscriptAnalyzer.analyze(window: window)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.analytics = result
                self.isLoadingAnalytics = false
            }
        }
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

    func refreshRunningSessions() {
        guard !isLoadingRunningSessions else { return }
        isLoadingRunningSessions = true
        let demo = isDemo
        let demoCount = demoRunningTasks

        Task.detached(priority: .utility) {
            let result = demo
                ? TranscriptAnalyzer.buildDemoRunningSessions(count: demoCount)
                : TranscriptAnalyzer.detectRunningSessions()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.runningSessions = result
                self.isLoadingRunningSessions = false
            }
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
                self.applyRefreshResult(result)
                self.now = Date()
                self.isLoading = false
            }
        }
        refreshRunningSessions()
        if showStats {
            refreshAnalytics()
        }
    }

    private func applyRefreshResult(_ result: UsageSnapshot) {
        if result.isOK {
            lastGoodSnapshot = result
            snapshot = result
            isStale = false
            lastError = nil
            lastErrorHint = nil

            let events = alertTracker.evaluate(result)
            deliverNotifications(for: events)
        } else if let cached = lastGoodSnapshot {
            snapshot = cached
            isStale = true
            lastError = result.error
            lastErrorHint = result.errorHint
        } else {
            snapshot = result
            isStale = false
            lastError = result.error
            lastErrorHint = result.errorHint
        }
    }

    private func checkForUpdatesIfNeeded() {
        guard !isDemo, !isCheckingUpdates else { return }

        let nowTs = Date().timeIntervalSince1970
        let lastCheck = UserDefaults.standard.double(forKey: Self.lastUpdateCheckKey)
        if lastCheck > 0, (nowTs - lastCheck) < Self.updateCheckInterval {
            return
        }

        isCheckingUpdates = true
        UserDefaults.standard.set(nowTs, forKey: Self.lastUpdateCheckKey)
        let currentVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.3.0"

        Task.detached(priority: .background) {
            let update = await UpdateChecker.fetchLatestRelease(currentVersion: currentVersion)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isCheckingUpdates = false
                if let update {
                    self.availableUpdate = update
                }
            }
        }
    }

    private func requestNotificationPermissionIfSafe() {
        guard canUseUserNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func deliverNotifications(for events: [QuotaAlertEvent]) {
        guard !events.isEmpty, alertsEnabled, canUseUserNotifications else { return }

        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let send = {
                for event in events {
                    let content = UNMutableNotificationContent()
                    switch event.kind {
                    case .lowQuota:
                        content.title = "Antigravity Quota Low"
                        content.body = "\(event.groupName) (\(event.bucketLabel)) is at \(Int(round(event.remainingPercent)))% remaining."
                    case .recovered:
                        content.title = "Antigravity Quota Reset"
                        content.body = "\(event.groupName) (\(event.bucketLabel)) recovered to \(Int(round(event.remainingPercent)))% remaining."
                    }
                    content.sound = .default
                    let kindTag = event.kind == .lowQuota ? "low" : "recovered"
                    let request = UNNotificationRequest(
                        identifier: "antigravity.\(event.key).\(kindTag)",
                        content: content,
                        trigger: nil
                    )
                    center.add(request, withCompletionHandler: nil)
                }
            }

            switch settings.authorizationStatus {
            case .authorized, .provisional:
                send()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted {
                        send()
                    }
                }
            default:
                break
            }
        }
    }

    private func startTimers() {
        refreshTimer = Timer.publish(every: intervalSeconds, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refresh()
                self?.checkForUpdatesIfNeeded()
            }

        runningTimer = Timer.publish(every: 8, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refreshRunningSessions()
            }

        countdownTimer = Timer.publish(every: 30, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] date in
                self?.now = date
            }
    }
}
