import AppKit
import Combine
import Foundation
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    private static let legacyLoginItemBundleIdentifier = "com.ct106.notiforward.LoginItem"
    private static let legacyLoginItemEnabledKey = "legacyLoginItemEnabled"
    enum CaptureStatus: Equatable { case starting, running, permissionRequired, failed(String) }
    enum TestStatus: Equatable { case idle, sending, succeeded, failed(String) }
    enum SettingsTab: Hashable { case general, rules, client }

    @Published var general = GeneralSettings()
    @Published var clients = ClientsSettings()
    @Published var externalClients = ExternalClientsSettings()
    @Published var rules = RuleConfiguration.initial
    @Published var catalog: [CatalogApp] = []
    @Published var recentSources: [RecentNotificationSource] = []
    @Published var captureStatus: CaptureStatus = .starting
    @Published var isPaused = false
    @Published var safetyPaused = false
    private var safetyResumeTask: Task<Void, Never>?
    @Published var isMenuBarVisible = true
    @Published var lastForwardedAt: Date?
    @Published var deliveryError: String?
    @Published var testStatus: TestStatus = .idle
    @Published var settingsTab: SettingsTab = .general

    let language = LanguageBundle.shared
#if !APP_STORE
    let updater = Updater()
#endif

    var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
    private var store: LocalStore?
    private var coordinator: ForwardCoordinator?
    private var monitorTask: Task<Void, Never>?
    private var registrationTasks: [UUID: Task<Void, Never>] = [:]
    @Published var registeringDeviceIDs: Set<UUID> = []
    private var hasStarted = false

    /// Mirrors whether a Bark key is saved, readable synchronously when scenes are built at launch.
    static var isBarkConfigured: Bool { UserDefaults.standard.bool(forKey: "barkConfigured") }

    var configuredClientCount: Int { clients.clients.filter(\.isConfigured).count }

    var isForwarding: Bool { captureStatus == .running && !isPaused && clients.clients.contains(where: \.isConfigured) }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        do {
            let store = try LocalStore()
            self.store = store
            let loaded = try await store.loadSettings()
            general = loaded.0
            rules = loaded.1
            clients = try await store.loadClients()
            externalClients = ExternalClientsSettings.copyingBark(from: general, into: try await store.loadExternalClients())
            if #available(macOS 13.0, *) {
                general.launchAtLogin = SMAppService.mainApp.status == .enabled
            } else {
                general.launchAtLogin = UserDefaults.standard.bool(forKey: Self.legacyLoginItemEnabledKey)
            }
            normalizeSharedBarkSettings()
            // Do not write settings merely because the app launched. A failed or partial
            // upgrade must never turn into an on-disk empty configuration.
            language.apply(general.language)
            UserDefaults.standard.set(general.isBarkConfigured, forKey: "barkConfigured")
            registerAllIfNeeded()
            let coordinator = ForwardCoordinator(store: store, settings: general, rules: rules, clients: clients)
            self.coordinator = coordinator
            let savedDeadline = UserDefaults.standard.double(forKey: "forwardSafetyPauseUntil")
            if savedDeadline > Date().timeIntervalSince1970 {
                pauseForSafety(until: Date(timeIntervalSince1970: savedDeadline))
            } else if UserDefaults.standard.bool(forKey: "forwardSafetyPaused") {
                pauseForSafety(until: Date().addingTimeInterval(300))
            }
            UserDefaults.standard.removeObject(forKey: "forwardSafetyPaused")
            monitorTask?.cancel()
            monitorTask = Task { [weak self] in await self?.runCapture(store: store, coordinator: coordinator) }
            catalog = await Task.detached(priority: .utility) { AppCatalog.load() }.value
            recentSources = try await store.recentSources()
        } catch {
            captureStatus = .failed(error.localizedDescription)
            AnalyticsManager.shared.track(.startup_failed)
        }
    }

    /// Opens the notification database and reads it whenever it changes, reopening after errors so that
    /// granting folder access takes effect without relaunching the app.
    private func runCapture(store: LocalStore, coordinator: ForwardCoordinator) async {
        while !Task.isCancelled {
            guard let folder = NotificationFolderAccess.resolveFolder() else {
                if captureStatus != .permissionRequired { Log.capture.notice("Waiting for notification folder access") }
                captureStatus = .permissionRequired
                AnalyticsManager.shared.trackOncePerDay(.notification_access_required)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                continue
            }
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            do {
                let reader = try NotificationDatabaseReader(folder: folder)
                // rec_id is an INTEGER PRIMARY KEY, not an AUTOINCREMENT sequence.
                // Notification Center can delete the newest rows and reuse their numbers.
                // Compare persisted content signatures instead of a numeric high-water mark.
                let initialRecords = try await reader.recentRecords(limit: Int(Int32.max))
                try await store.recordRecentSources(from: initialRecords)
                recentSources = try await store.recentSources()
                var seen: Set<String>
                if let saved = try await store.captureSnapshot() {
                    seen = saved
                } else {
                    // First launch / upgrade establishes a baseline without replaying history.
                    seen = Set(initialRecords.map(\.captureSignature))
                    try await store.saveCaptureSnapshot(seen)
                }
                captureStatus = .running
                AnalyticsManager.shared.trackOncePerDay(.capture_ready)
                Log.capture.info("Capturing with \(seen.count) known notification(s)")
                let monitor = DatabaseChangeMonitor(databasePath: reader.databasePath)
                defer { monitor.stop() }
                while !Task.isCancelled {
                    let records = try await reader.recentRecords(limit: Int(Int32.max)).reversed()
                    let snapshot = Set(records.map(\.captureSignature))
                    let changed = records.filter { !seen.contains($0.captureSignature) }
                    if !changed.isEmpty {
                        Log.capture.info("Read \(changed.count) new or updated notification(s)")
                        try await store.recordRecentSources(from: changed)
                        recentSources = try await store.recentSources()
                    }
                    if !isPaused {
                        for notification in changed {
                            _ = try await coordinator.receive(notification)
                        }
                    }
                    // Persist before delivery, so reopening cannot enqueue already sent records.
                    // Paused notifications are also acknowledged and skipped on resume.
                    if snapshot != seen {
                        try await store.saveCaptureSnapshot(snapshot)
                        seen = snapshot
                    }
                    if !isPaused { await deliverPending(coordinator) }
                    // Sleep until Notification Center writes its database. The timeout is only a
                    // safety net for missed file events and delivery retries.
                    await monitor.waitForChange(timeout: 5)
                    // Notification Center writes several times per notification; let it settle.
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            } catch NotificationDatabaseError.permissionDenied {
                if captureStatus != .permissionRequired {
                    Log.capture.notice("Notification folder is not readable (scope active: \(scoped)); waiting for access")
                }
                captureStatus = .permissionRequired
                AnalyticsManager.shared.trackOncePerDay(.notification_access_required)
            } catch {
                Log.capture.error("Capture failed: \(error.localizedDescription, privacy: .public)")
                captureStatus = .failed(error.localizedDescription)
                AnalyticsManager.shared.trackOncePerDay(.capture_failed)
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
    }

    private func deliverPending(_ coordinator: ForwardCoordinator) async {
        do {
            if try await coordinator.flush() > 0 {
                lastForwardedAt = Date()
                AnalyticsManager.shared.trackOncePerDay(.forwarding_succeeded)
                if deliveryError != nil { AnalyticsManager.shared.trackOncePerDay(.forwarding_recovered) }
                deliveryError = nil
            }
        } catch is DeliverySafetyError {
            AnalyticsManager.shared.trackOncePerDay(.safety_pause_triggered)
            pauseForSafety(until: Date().addingTimeInterval(300))
        } catch {
            deliveryError = error.localizedDescription
            AnalyticsManager.shared.trackOncePerDay(.forwarding_failed)
        }
    }

    func saveSettings() {
        language.apply(general.language)
        UserDefaults.standard.set(general.isBarkConfigured, forKey: "barkConfigured")
        guard let store else { return }
        rules.updatedAt = Date()
        let general = general, rules = rules
        let externalClients = externalClients
        let clients = clients
        Task {
            try? await store.save(general: general)
            try? await store.save(rules: rules)
            try? await store.save(externalClients: externalClients)
            try? await store.save(clients: clients)
            await coordinator?.update(settings: general, rules: rules, clients: clients)
        }
    }

    func addExternalClient() {
        externalClients.clients.append(ExternalClientConfiguration())
        saveSettings()
    }

    func updateExternalClient(_ client: ExternalClientConfiguration) {
        guard let index = externalClients.clients.firstIndex(where: { $0.id == client.id }) else { return }
        externalClients.clients[index] = client
        saveSettings()
    }

    func removeExternalClient(id: UUID) {
        externalClients.clients.removeAll { $0.id == id }
        saveSettings()
    }

    func addClient(_ client: ClientConfiguration = .webhook(ExternalClientConfiguration())) {
        clients.clients.append(client)
        saveSettings()
        AnalyticsManager.shared.track(.client_added)
    }

    func updateClient(_ client: ClientConfiguration) {
        guard let index = clients.clients.firstIndex(where: { $0.id == client.id }) else { return }
        let previous = clients.clients[index]
        clients.clients[index] = client
        saveSettings()
        guard previous != client else { return }
        let analytics = AnalyticsManager.shared
        analytics.track(.client_configuration_saved)
        if !previous.isConfigured && client.isConfigured { analytics.track(.client_configured) }
        if case .bark(let before) = previous, case .bark(let after) = client {
            if before.groupByApp != after.groupByApp { analytics.track(after.groupByApp ? .bark_grouping_enabled : .bark_grouping_disabled) }
            if before.showsAppIcon != after.showsAppIcon { analytics.track(after.showsAppIcon ? .bark_icons_enabled : .bark_icons_disabled) }
            if before.opensAppOnTap != after.opensAppOnTap { analytics.track(after.opensAppOnTap ? .bark_open_on_tap_enabled : .bark_open_on_tap_disabled) }
            if before.level != after.level { analytics.track(.bark_level_changed) }
        }
    }

    func removeClient(id: UUID) {
        guard clients.clients.contains(where: { $0.id == id }) else { return }
        clients.clients.removeAll { $0.id == id }
        saveSettings()
        AnalyticsManager.shared.track(.client_removed)
    }

    /// Accepts a device token, a bare key or a full Bark URL pasted from the iPhone app.
    func addBarkDevice() {
        var device = sharedBarkConfiguration
        device.id = UUID()
        device.name = ""
        device.deviceKey = ""
        device.deviceToken = ""
        general.barkDevices.append(device)
        saveSettings()
    }

    func removeBarkDevice(id: UUID) {
        guard general.barkDevices.contains(where: { $0.id == id }) else { return }
        registrationTasks[id]?.cancel()
        registrationTasks[id] = nil
        registeringDeviceIDs.remove(id)
        general.barkDevices.removeAll { $0.id == id }
        deliveryError = nil
        testStatus = .idle
        saveSettings()
    }

    func setBarkInput(_ input: String, deviceID: UUID) {
        guard let index = general.barkDevices.firstIndex(where: { $0.id == deviceID }) else { return }
        let previousServer = general.barkDevices[index].serverURL
        general.barkDevices[index].apply(input: input)
        if general.barkDevices[index].serverURL != previousServer {
            setBarkServer(general.barkDevices[index].serverURL)
        }
        deliveryError = nil
        testStatus = .idle
        saveSettings()
        registerIfNeeded(deviceID: deviceID)
    }

    var sharedBarkConfiguration: BarkConfiguration {
        general.barkDevices.first ?? BarkConfiguration()
    }

    private func normalizeSharedBarkSettings() {
        guard let shared = general.barkDevices.first else { return }
        for index in general.barkDevices.indices.dropFirst() {
            general.barkDevices[index].serverURL = shared.serverURL
            general.barkDevices[index].level = shared.level
            general.barkDevices[index].groupByApp = shared.groupByApp
            general.barkDevices[index].opensAppOnTap = shared.opensAppOnTap
            general.barkDevices[index].showsAppIcon = shared.showsAppIcon
        }
    }

    /// Keys are issued per server, so registered keys are refreshed when the shared server changes.
    func setBarkServer(_ serverURL: String) {
        for index in general.barkDevices.indices {
            general.barkDevices[index].serverURL = serverURL
            if !general.barkDevices[index].deviceToken.isEmpty { general.barkDevices[index].deviceKey = "" }
        }
        saveSettings()
        registerAllIfNeeded()
    }

    func resetBarkServer() {
        setBarkServer(BarkConfiguration.defaultServer)
    }

    func setBarkLevel(_ level: BarkLevel) {
        for index in general.barkDevices.indices { general.barkDevices[index].level = level }
        saveSettings()
    }

    func setBarkGroupByApp(_ enabled: Bool) {
        for index in general.barkDevices.indices { general.barkDevices[index].groupByApp = enabled }
        saveSettings()
    }

    func setBarkShowsAppIcon(_ enabled: Bool) {
        for index in general.barkDevices.indices { general.barkDevices[index].showsAppIcon = enabled }
        saveSettings()
    }

    func setBarkOpensAppOnTap(_ enabled: Bool) {
        for index in general.barkDevices.indices { general.barkDevices[index].opensAppOnTap = enabled }
        saveSettings()
    }

    func isRegistering(deviceID: UUID) -> Bool { registeringDeviceIDs.contains(deviceID) }

    private func registerAllIfNeeded() {
        for device in general.barkDevices { registerIfNeeded(deviceID: device.id) }
    }

    private func registerIfNeeded(deviceID: UUID) {
        registrationTasks[deviceID]?.cancel()
        registrationTasks[deviceID] = nil
        registeringDeviceIDs.remove(deviceID)
        guard let configuration = general.barkDevices.first(where: { $0.id == deviceID }), configuration.needsRegistration else { return }
        registeringDeviceIDs.insert(deviceID)
        registrationTasks[deviceID] = Task {
            defer {
                registeringDeviceIDs.remove(deviceID)
                registrationTasks[deviceID] = nil
            }
            do {
                let key = try await BarkClient().register(configuration: configuration)
                guard !Task.isCancelled,
                      let index = general.barkDevices.firstIndex(where: { $0.id == deviceID }),
                      general.barkDevices[index].deviceToken == configuration.deviceToken,
                      general.barkDevices[index].serverURL == configuration.serverURL else { return }
                general.barkDevices[index].deviceKey = key
                deliveryError = nil
                saveSettings()
            } catch {
                guard !Task.isCancelled else { return }
                deliveryError = error.localizedDescription
            }
        }
    }

    func sendTest() {
        let configuredClients = clients.clients.filter(\.isConfigured)
        guard !configuredClients.isEmpty else { return }
        testStatus = .sending
        AnalyticsManager.shared.track(.test_notification_requested)
        Task {
            let failures = await withTaskGroup(of: String?.self, returning: [String].self) { group in
                for configuration in configuredClients {
                    group.addTask {
                        do {
                            let notification = CapturedNotification(
                                id: UUID(), databaseID: 0,
                                sourceBundleID: Bundle.main.bundleIdentifier ?? "com.ct106.notiforward",
                                sourceAppName: appName, title: "", subtitle: "",
                                body: L("Test notification from \(Host.current().localizedName ?? "Mac")"),
                                originalDate: Date(), capturedDate: Date()
                            )
                            try await ClientSender().send(notification, to: configuration)
                            return nil
                        } catch {
                            return error.localizedDescription
                        }
                    }
                }
                var errors: [String] = []
                for await error in group { if let error { errors.append(error) } }
                return errors
            }
            if failures.isEmpty {
                testStatus = .succeeded
                AnalyticsManager.shared.track(.test_notification_sent)
            } else {
                testStatus = .failed(failures.joined(separator: "; "))
                AnalyticsManager.shared.track(.test_notification_failed)
            }
        }
    }

    func sendTest(to client: ClientConfiguration) async throws {
        let notification = CapturedNotification(
            id: UUID(), databaseID: 0,
            sourceBundleID: Bundle.main.bundleIdentifier ?? "com.ct106.notiforward",
            sourceAppName: appName, title: "", subtitle: "",
            body: L("Test notification from \(Host.current().localizedName ?? "Mac")"),
            originalDate: Date(), capturedDate: Date()
        )
        AnalyticsManager.shared.track(.test_notification_requested)
        do {
            try await ClientSender().send(notification, to: client)
            AnalyticsManager.shared.track(.test_notification_sent)
        } catch {
            AnalyticsManager.shared.track(.test_notification_failed)
            throw error
        }
    }

    private func pauseForSafety(until deadline: Date) {
        safetyResumeTask?.cancel()
        safetyPaused = true
        isPaused = true
        UserDefaults.standard.set(deadline.timeIntervalSince1970, forKey: "forwardSafetyPauseUntil")
        safetyResumeTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0, deadline.timeIntervalSinceNow) * 1_000_000_000))
            } catch { return }
            guard let self, self.safetyPaused else { return }
            await self.coordinator?.resetSafety()
            guard !Task.isCancelled else { return }
            self.safetyPaused = false
            self.isPaused = false
            AnalyticsManager.shared.trackOncePerDay(.safety_pause_recovered)
            UserDefaults.standard.removeObject(forKey: "forwardSafetyPauseUntil")
        }
    }

    func togglePaused() {
        if isPaused {
            safetyResumeTask?.cancel()
            Task {
                await coordinator?.resetSafety()
                safetyPaused = false
                UserDefaults.standard.removeObject(forKey: "forwardSafetyPauseUntil")
                isPaused = false
                AnalyticsManager.shared.track(.forwarding_resumed)
            }
        } else {
            isPaused = true
            AnalyticsManager.shared.track(.forwarding_paused)
        }
    }
    func hideMenuBar() {
        guard isMenuBarVisible else { return }
        isMenuBarVisible = false
        AnalyticsManager.shared.track(.menu_bar_hidden)
    }
    func restoreMenuBar() {
        guard !isMenuBarVisible else { return }
        isMenuBarVisible = true
        AnalyticsManager.shared.track(.menu_bar_restored)
    }

    func requestNotificationAccess() {
        AnalyticsManager.shared.track(.notification_access_requested)
        NotificationFolderAccess.request()
    }

    func updateLaunchAtLogin(_ enabled: Bool) {
        let previous = general.launchAtLogin
        if #available(macOS 13.0, *) {
            do {
                if enabled && SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
                if !enabled && SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            } catch {}
            general.launchAtLogin = SMAppService.mainApp.status == .enabled
        } else {
            let succeeded = SMLoginItemSetEnabled(Self.legacyLoginItemBundleIdentifier as CFString, enabled)
            if succeeded {
                UserDefaults.standard.set(enabled, forKey: Self.legacyLoginItemEnabledKey)
                general.launchAtLogin = enabled
            }
        }
        saveSettings()
        if general.launchAtLogin != enabled {
            AnalyticsManager.shared.track(.launch_at_login_failed)
        } else if previous != general.launchAtLogin {
            AnalyticsManager.shared.track(enabled ? .launch_at_login_enabled : .launch_at_login_disabled)
        }
    }
}
