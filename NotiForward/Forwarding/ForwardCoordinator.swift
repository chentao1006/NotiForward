import Foundation

actor ForwardCoordinator {
    /// Queued notifications older than this are dropped instead of delivered late.
    private static let maximumPendingAge: TimeInterval = 6 * 3_600

    private let store: LocalStore
    private let send: @Sendable (CapturedNotification, ClientConfiguration) async throws -> Void
    private var isFlushing = false
    private var safety = DeliverySafety()
    private var settings: GeneralSettings
    private var rules: RuleConfiguration
    private var clients: ClientsSettings
    private var consecutiveFailures = 0
    private var retryAfter: Date?

    init(store: LocalStore, settings: GeneralSettings, rules: RuleConfiguration, clients: ClientsSettings,
         send: @escaping @Sendable (CapturedNotification, ClientConfiguration) async throws -> Void = {
             try await ClientSender().send($0, to: $1)
         }) {
        self.store = store
        self.settings = settings
        self.rules = rules
        self.clients = clients
        self.send = send
    }

    func update(settings: GeneralSettings, rules: RuleConfiguration, clients: ClientsSettings) {
        if clients != self.clients { resetBackoff() }
        self.settings = settings
        self.rules = rules
        self.clients = clients
    }

    /// Queues the notification if it passes the rules. Nothing is queued while Bark is unconfigured,
    /// and old notifications found after a long gap (e.g. the app was not running) are skipped.
    func receive(_ notification: CapturedNotification) async throws -> Bool {
        safety.refresh(now: Date())
        guard !safety.isTripped else { throw DeliverySafetyError.paused }
        let source = "#\(notification.databaseID) \(notification.sourceBundleID)"
        let deviceIDs = clients.clients.filter { $0.isConfigured && $0.acceptsSource(notification) }.map(\.id)
        guard !deviceIDs.isEmpty else {
            Log.forward.info("Skipped \(source, privacy: .public): no eligible clients (unconfigured or feedback loop)")
            return false
        }
        guard notification.originalDate > Date().addingTimeInterval(-Self.maximumPendingAge) else {
            Log.forward.info("Skipped \(source, privacy: .public): older than \(Int(Self.maximumPendingAge / 3_600))h")
            return false
        }
        let decision = RuleEngine.evaluate(notification, rules: rules)
        guard decision == .forward else {
            Log.forward.info("Skipped \(source, privacy: .public): \(String(describing: decision), privacy: .public)")
            return false
        }
        try await store.enqueue(notification, deviceIDs: deviceIDs)
        Log.forward.info("Queued \(source, privacy: .public): \(notification.title, privacy: .private)")
        return true
    }

    /// Delivers queued notifications in order and returns how many were sent.
    /// After a failure, delivery backs off exponentially up to one minute.
    func flush() async throws -> Int {
        // Actors are reentrant at await points: two flushes must not send the same pending row.
        safety.refresh(now: Date())
        guard !safety.isTripped else { throw DeliverySafetyError.paused }
        guard !isFlushing else { return 0 }
        isFlushing = true
        defer { isFlushing = false }
        try await store.purgePending(olderThan: Date().addingTimeInterval(-Self.maximumPendingAge))
        let configuredDevices = clients.clients.filter(\.isConfigured)
        guard !configuredDevices.isEmpty else { return 0 }
        if let retryAfter, retryAfter > Date() { return 0 }
        var sent = 0
        for var pending in try await store.pendingNotifications() {
            let notification = pending.notification
            let targetIDs = pending.remainingDeviceIDs.isEmpty ? Set(configuredDevices.map(\.id)) : Set(pending.remainingDeviceIDs)
            let targets = configuredDevices.filter { targetIDs.contains($0.id) && $0.acceptsSource(notification) }
            if targets.isEmpty {
                try await store.removePending(id: notification.id)
                continue
            }
            try safety.check(notification, now: Date())
            let failures = await withTaskGroup(of: (UUID, String?).self, returning: [(UUID, String?)].self) { group in
                for configuration in targets {
                    group.addTask { [send] in
                        do {
                            try await send(notification, configuration)
                            return (configuration.id, nil)
                        } catch {
                            return (configuration.id, error.localizedDescription)
                        }
                    }
                }
                var results: [(UUID, String?)] = []
                for await result in group { results.append(result) }
                return results.filter { $0.1 != nil }
            }
            if !failures.isEmpty {
                pending.remainingDeviceIDs = failures.map(\.0)
                try await store.updatePending(pending)
                consecutiveFailures += 1
                let delay = min(60, pow(2, Double(consecutiveFailures)))
                retryAfter = Date().addingTimeInterval(delay)
                let message = failures.compactMap(\.1).joined(separator: "; ")
                Log.forward.error("Send failed for #\(notification.databaseID) on \(failures.count) device(s), retrying in \(Int(delay))s: \(message, privacy: .public)")
                throw BarkError.multipleDevices(message)
            }
            Log.forward.info("Sent #\(notification.databaseID) \(notification.sourceBundleID, privacy: .public) to \(targets.count) Bark device(s)")
            try await store.removePending(id: notification.id)
            resetBackoff()
            sent += 1
        }
        return sent
    }

    func resetSafety() { safety = DeliverySafety() }

    private func resetBackoff() {
        consecutiveFailures = 0
        retryAfter = nil
    }
}


enum DeliverySafetyError: Error { case paused }

/// Channel-independent circuit breaker. A repeated preview is a suspicion, not proof of a loop.
/// Stop before the sixth identical notification or the 31st notification in a rolling minute.
struct DeliverySafety {
    private struct Sample {
        let id: UUID
        let fingerprint: [String]
        let date: Date
    }
    private var samples: [Sample] = []
    private(set) var pausedUntil: Date?
    var isTripped: Bool { pausedUntil != nil }

    mutating func refresh(now: Date) {
        if let pausedUntil, now >= pausedUntil { self = DeliverySafety() }
    }

    mutating func check(_ notification: CapturedNotification, now: Date) throws {
        refresh(now: now)
        guard !isTripped else { throw DeliverySafetyError.paused }
        samples.removeAll { now.timeIntervalSince($0.date) >= 60 }
        // Retrying the same queue record is not a new notification.
        guard !samples.contains(where: { $0.id == notification.id }) else { return }
        let fingerprint = [notification.sourceBundleID.lowercased(), notification.title,
                           notification.subtitle, notification.body]
        if samples.count >= 30 || samples.filter({ $0.fingerprint == fingerprint }).count >= 5 {
            pausedUntil = now.addingTimeInterval(300)
            throw DeliverySafetyError.paused
        }
        samples.append(Sample(id: notification.id, fingerprint: fingerprint, date: now))
    }
}
