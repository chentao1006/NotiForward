#if !APP_STORE
import AppKit
import Combine
import Sparkle

/// Sparkle updates for the direct download. The App Store build is updated by the App Store,
/// so this file isn't compiled into it.
@MainActor
final class Updater: ObservableObject {
    private let reminders = UpdateReminders()
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: reminders
    )

    /// Mirrors Sparkle's setting so SwiftUI can observe it.
    @Published var automaticallyChecks: Bool {
        didSet {
            controller.updater.automaticallyChecksForUpdates = automaticallyChecks
            if oldValue != automaticallyChecks {
                AnalyticsManager.shared.track(automaticallyChecks ? .automatic_updates_enabled : .automatic_updates_disabled)
            }
        }
    }

    init() {
        automaticallyChecks = false
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
    }

    func checkForUpdates() {
        AnalyticsManager.shared.track(.update_check_requested)
        // A menu bar app isn't frontmost, so Sparkle's window would open behind other apps.
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }
}
/// A menu bar app isn't frontmost, so an update found by a scheduled check would open behind
/// other windows. Bring the app forward whenever Sparkle shows an update.
private final class UpdateReminders: NSObject, SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        Task { @MainActor in NSApp.activate(ignoringOtherApps: true) }
    }
}
#endif
