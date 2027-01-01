import Aptabase
import Foundation

/// Sends anonymous product-usage events only. Never attach notification content,
/// Bark credentials, rule values, bundle identifiers, or other user data.
@MainActor
final class AnalyticsManager {
    static let shared = AnalyticsManager()

    // Only fixed, content-free event names may cross the analytics boundary.
    enum Event: String, CaseIterable {
        case app_started
        case daily_check_in
        case test_notification_sent
        case test_notification_requested
        case test_notification_failed
        case forwarding_resumed
        case forwarding_paused
        case notification_access_requested
        case notification_access_required
        case capture_ready
        case capture_failed
        case startup_failed
        case forwarding_succeeded
        case forwarding_failed
        case forwarding_recovered
        case safety_pause_triggered
        case safety_pause_recovered
        case settings_opened
        case settings_general_opened
        case settings_clients_opened
        case settings_rules_opened
        case client_added
        case client_configuration_saved
        case client_configured
        case client_removed
        case client_editor_opened
        case client_editor_cancelled
        case bark_grouping_enabled
        case bark_grouping_disabled
        case bark_icons_enabled
        case bark_icons_disabled
        case bark_open_on_tap_enabled
        case bark_open_on_tap_disabled
        case bark_level_changed
        case app_filter_mode_changed
        case app_filter_apps_added
        case app_filter_apps_removed
        case keyword_editor_opened
        case keyword_profile_added
        case keyword_profile_removed
        case keyword_filter_enabled
        case keyword_filter_disabled
        case keyword_rule_added
        case keyword_rule_removed
        case keyword_rule_mode_changed
        case launch_at_login_enabled
        case launch_at_login_disabled
        case launch_at_login_failed
        case menu_bar_hidden
        case menu_bar_restored
        case language_changed
        case update_check_requested
        case automatic_updates_enabled
        case automatic_updates_disabled
    }

    private static let appKey = "A-SH-f5781f458acf70e76338892ae8a0455b"
    private var isInitialized = false
    private var dailyCheckInTimer: Timer?

    private init() {}

    func start() {
#if DEBUG
        // Development builds and screenshot fixtures must not pollute production analytics.
        return
#else
        guard !isInitialized else { return }
        isInitialized = true

        Aptabase.shared.initialize(appKey: Self.appKey, with: InitOptions(host: "https://appstats.ct106.cc"))
        track(.app_started)
        scheduleNextDailyCheckIn()
#endif
    }

    func track(_ event: Event) {
        guard isInitialized else { return }
        Aptabase.shared.trackEvent(event.rawValue)
        // Menu-bar apps may start after the SDK's active-state flush trigger.
        Aptabase.shared.flush()
    }

    // Background delivery/capture loops may retry every few seconds. Record each
    // result at most once per local day, regardless of notification volume.
    func trackOncePerDay(_ event: Event) {
        guard isInitialized else { return }
        let key = "anonymousAnalyticsDay." + event.rawValue
        let now = Date()
        if let last = UserDefaults.standard.object(forKey: key) as? Date,
           Calendar.autoupdatingCurrent.isDate(last, inSameDayAs: now) { return }
        UserDefaults.standard.set(now, forKey: key)
        track(event)
    }

    private func scheduleNextDailyCheckIn() {
        dailyCheckInTimer?.invalidate()

        guard let nextMidnight = Calendar.autoupdatingCurrent.nextDate(
            after: Date(),
            matching: DateComponents(hour: 0, minute: 0, second: 0),
            matchingPolicy: .nextTime
        ) else { return }

        dailyCheckInTimer = Timer(fire: nextMidnight, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.track(.daily_check_in)
                self?.scheduleNextDailyCheckIn()
            }
        }
        if let dailyCheckInTimer {
            RunLoop.main.add(dailyCheckInTimer, forMode: .common)
        }
    }
}
