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
