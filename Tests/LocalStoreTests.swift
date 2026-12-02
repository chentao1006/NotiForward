import Foundation
import Testing

@Suite struct LocalStoreSafetyTests {
    @Test func unifiedMigrationPreservesLegacySettingsAndDoesNotRepeat() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NotiForwardMigration-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalStore(databaseURL: directory.appendingPathComponent("settings.sqlite"))
        var general = GeneralSettings()
        var device = BarkConfiguration()
        device.apply(input: "legacy-fixture")
        general.barkDevices = [device]
        var rules = RuleConfiguration()
        rules.updatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        rules.appBundleIDs = ["com.example.chat"]
        try await store.save(general: general)
        try await store.save(rules: rules)
        let first = try await store.loadClients()
        #expect(first.clients.map(\.id) == [device.id])
        let second = try await store.loadClients()
        #expect(first == second)
        try await store.save(clients: ClientsSettings())
        let empty = try await store.loadClients()
        #expect(empty.clients.isEmpty)
        let legacy = try await store.loadSettings()
        #expect(legacy.0 == general)
        #expect(legacy.1 == rules)
    }
    @Test func preservesThePreviousGeneralSettingsBeforeOverwrite() async throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NotiForwardTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalStore(databaseURL: directory.appendingPathComponent("settings.sqlite"))
        var first = GeneralSettings()
        var device = BarkConfiguration(); device.apply(input: "original-device-key")
        first.barkDevices = [device]
        try await store.save(general: first)
        var replacement = first
        replacement.barkDevices[0].apply(input: "replacement-device-key")
        try await store.save(general: replacement)
        let backups = try await store.generalBackups()
        #expect(backups.count == 1)
        #expect(backups[0].barkDevices[0].trimmedKey == "original-device-key")
    }
}

private actor DeliveryRecorder {
    var destinations: [UUID] = []
    func record(_ id: UUID) { destinations.append(id) }
}

@Suite struct ForwardLoopSafetyTests {
    private func notification(bundle: String = "ru.keepcoder.Telegram", app: String = "Telegram") -> CapturedNotification {
        CapturedNotification(id: UUID(), databaseID: 1, sourceBundleID: bundle, sourceAppName: app,
                             title: "Telegram", subtitle: "", body: "您有一条新消息",
                             originalDate: Date(), capturedDate: Date())
    }

    @Test(arguments: ExternalClientKind.allCases)
    func repeatedNotificationsTripForEveryChannel(kind: ExternalClientKind) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalStore(databaseURL: directory.appendingPathComponent("settings.sqlite"))
        let client = ClientConfiguration(ExternalClientConfiguration(kind: kind, endpoint: "https://example.com", token: "test", recipient: "chat"))
        let recorder = DeliveryRecorder()
        let coordinator = ForwardCoordinator(store: store, settings: GeneralSettings(), rules: RuleConfiguration(),
            clients: ClientsSettings(clients: [client]), send: { _, client in await recorder.record(client.id) })
        // Existing queue entries get the same protection as newly captured notifications.
        for _ in 0..<6 { try await store.enqueue(notification(bundle: "com.apple.mail", app: "Mail"), deviceIDs: [client.id]) }
        await #expect(throws: DeliverySafetyError.self) { try await coordinator.flush() }
        #expect(await recorder.destinations.count == 5)
        await #expect(throws: DeliverySafetyError.self) { try await coordinator.flush() }
        #expect(await recorder.destinations.count == 5)
        await coordinator.resetSafety()
        #expect(try await coordinator.flush() == 1)
        #expect(try await store.pendingNotifications().isEmpty)
    }

    @Test func windowExpiryRetriesAndChangingContent() throws {
        var safety = DeliverySafety()
        let start = Date()
        let sameRecord = notification()
        for _ in 0..<40 { try safety.check(sameRecord, now: start) }
        #expect(!safety.isTripped)
        for _ in 0..<4 { try safety.check(notification(), now: start) }
        try safety.check(notification(), now: start.addingTimeInterval(60))
        #expect(!safety.isTripped)
        safety = DeliverySafety()
        for index in 0..<30 {
            try safety.check(notification(bundle: "source.\(index)", app: "Any app"), now: start)
        }
        #expect(throws: DeliverySafetyError.self) {
            try safety.check(notification(bundle: "another.source"), now: start)
        }
        #expect(safety.isTripped)
        #expect(throws: DeliverySafetyError.self) {
            try safety.check(notification(), now: start.addingTimeInterval(299))
        }
        try safety.check(notification(), now: start.addingTimeInterval(300))
        #expect(!safety.isTripped)
    }

    @Test func concurrentFlushDoesNotSendPendingNotificationTwice() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalStore(databaseURL: directory.appendingPathComponent("settings.sqlite"))
        var bark = BarkConfiguration(); bark.apply(input: "test-key")
        let recorder = DeliveryRecorder()
        let coordinator = ForwardCoordinator(store: store, settings: GeneralSettings(), rules: RuleConfiguration(),
            clients: ClientsSettings(clients: [.bark(bark)]), send: { _, client in
                await recorder.record(client.id)
                try await Task.sleep(nanoseconds: 100_000_000)
            })
        _ = try await coordinator.receive(notification())
        async let first = coordinator.flush()
        while await recorder.destinations.isEmpty { await Task.yield() }
        let second = try await coordinator.flush()
        #expect(second == 0)
        #expect(try await first == 1)
        #expect(await recorder.destinations == [bark.id])
    }
}


@Suite struct SameServiceRoutingTests {
    private func notification(_ app: String, bundle: String = "unknown") -> CapturedNotification {
        CapturedNotification(id: UUID(), databaseID: 1, sourceBundleID: bundle, sourceAppName: app,
                             title: "Telegram in the message title", subtitle: "", body: "message",
                             originalDate: Date(), capturedDate: Date())
    }

    @Test(arguments: ExternalClientKind.allCases.filter { $0 != .webhook })
    func allNamedServicesRejectTheirOwnSource(kind: ExternalClientKind) {
        let client = ClientConfiguration(ExternalClientConfiguration(kind: kind))
        #expect(!client.acceptsSource(notification(kind.rawValue)))
        #expect(!client.acceptsSource(notification("Unknown", bundle: "com.example." + kind.rawValue + ".helper")))
        #expect(client.acceptsSource(notification("Mail", bundle: "com.apple.mail")))
    }

    @Test func displayedSourceMatchingChannelIsNeverForwarded() async throws {
        let target = ClientConfiguration.telegram(ExternalClientConfiguration(kind: .telegram, endpoint: "invalid", token: "test", recipient: "test"))
        let message = notification("Telegram", bundle: "unknown.source")
        #expect(!target.acceptsSource(message))
        #expect(ClientConfiguration.bark(BarkConfiguration()).acceptsSource(message))
        try await ClientSender().send(message, to: target)
    }

    @Test func finalSenderRejectsRealTelegramBundleAndMirroredIdentity() async throws {
        let target = ClientConfiguration.telegram(ExternalClientConfiguration(kind: .telegram, endpoint: "invalid", token: "test", recipient: "test"))
        // Invalid endpoint guarantees a missed guard fails without making a network request.
        try await ClientSender().send(notification("ru.keepcoder.telegram", bundle: "ru.keepcoder.telegram"), to: target)
        try await ClientSender().send(notification("Unknown", bundle: "ph.telegra.Telegraph"), to: target)
    }

    @Test func barkAndWebhookAndWeChatRouting() {
        #expect(!ClientConfiguration.bark(BarkConfiguration()).acceptsSource(notification("Bark")))
        let telegram = ClientConfiguration.telegram(ExternalClientConfiguration(kind: .telegram))
        #expect(!telegram.acceptsSource(notification("Unknown", bundle: "org.telegram.desktop")))
        #expect(!telegram.acceptsSource(notification("Telegram Lite")))
        for kind in [ExternalClientKind.pushPlus, .serverChan] {
            #expect(!ClientConfiguration(ExternalClientConfiguration(kind: kind)).acceptsSource(notification("微信", bundle: "com.tencent.xinWeChat")))
        }
        let webhook = ClientConfiguration.webhook(ExternalClientConfiguration(endpoint: "https://discord.com/api/webhooks/example"))
        #expect(!webhook.acceptsSource(notification("Discord")))
        #expect(webhook.acceptsSource(notification("Telegram")))
        let custom = ClientConfiguration.webhook(ExternalClientConfiguration(endpoint: "https://discord.com.example.org/hook"))
        #expect(custom.acceptsSource(notification("Discord")))
    }

    @Test func sameServiceIsRemovedFromNewAndExistingQueueButOthersStillReceive() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalStore(databaseURL: directory.appendingPathComponent("settings.sqlite"))
        let telegram = ClientConfiguration.telegram(ExternalClientConfiguration(kind: .telegram, token: "test", recipient: "chat"))
        var bark = BarkConfiguration(); bark.apply(input: "test-key")
        let recorder = DeliveryRecorder()
        let coordinator = ForwardCoordinator(store: store, settings: GeneralSettings(), rules: RuleConfiguration(),
            clients: ClientsSettings(clients: [telegram, .bark(bark)]), send: { _, client in await recorder.record(client.id) })
        _ = try await coordinator.receive(notification("Telegram"))
        #expect(try await store.pendingNotifications().first?.remainingDeviceIDs == [bark.id])
        _ = try await coordinator.flush()
        try await store.enqueue(notification("Telegram"), deviceIDs: [telegram.id])
        _ = try await coordinator.flush()
        #expect(await recorder.destinations == [bark.id])
        #expect(try await store.pendingNotifications().isEmpty)
    }
}
