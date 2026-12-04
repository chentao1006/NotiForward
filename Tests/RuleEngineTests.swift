import Foundation
import Testing

@Suite struct RuleEngineTests {
    private func notification(bundleID: String = "com.example.mail", title: String = "Invoice", body: String = "Your order shipped") -> CapturedNotification {
        CapturedNotification(id: UUID(), databaseID: 1, sourceBundleID: bundleID, sourceAppName: "Mail",
                             title: title, subtitle: "", body: body, originalDate: Date(), capturedDate: Date())
    }

    @Test func forwardsEverythingByDefault() {
        #expect(RuleEngine.evaluate(notification(), rules: .initial) == .forward)
    }

    @Test func neverForwardsItself() {
        #expect(RuleEngine.evaluate(notification(bundleID: "com.ct106.notiforward"), rules: .initial) == .blockedSelf)
    }

    @Test func appBlockAndAllowLists() {
        var rules = RuleConfiguration.initial
        rules.appBundleIDs = ["com.example.mail"]
        #expect(RuleEngine.evaluate(notification(), rules: rules) == .blockedByApp)
        rules.appMode = .onlyAllowed
        #expect(RuleEngine.evaluate(notification(), rules: rules) == .forward)
        #expect(RuleEngine.evaluate(notification(bundleID: "com.example.chat"), rules: rules) == .blockedByApp)
    }

    @Test func matchesLowercasedBundleIDsFromNotificationDatabase() {
        var rules = RuleConfiguration.initial
        rules.appMode = .onlyAllowed
        rules.appBundleIDs = ["ru.keepcoder.Telegram"]
        #expect(RuleEngine.evaluate(notification(bundleID: "ru.keepcoder.telegram"), rules: rules) == .forward)
    }

    @Test func keywordsMatchCaseInsensitivelyAndIgnoreBlankLines() {
        var rules = RuleConfiguration.initial
        rules.setKeywordConfiguration(KeywordFilterConfiguration(
            enabled: true,
            rules: [
                KeywordFilterRule(keyword: ""),
                KeywordFilterRule(keyword: "  "),
                KeywordFilterRule(keyword: "SHIPPED")
            ]
        ))
        #expect(RuleEngine.evaluate(notification(), rules: rules) == .blockedByKeyword)
        #expect(RuleEngine.evaluate(notification(title: "Hello", body: "No match"), rules: rules) == .forward)
        rules.setKeywordConfiguration(KeywordFilterConfiguration(
            enabled: true,
            rules: [KeywordFilterRule(keyword: "shipped", mode: .allowed)]
        ))
        #expect(RuleEngine.evaluate(notification(), rules: rules) == .forward)
        #expect(RuleEngine.evaluate(notification(body: "Hello"), rules: rules) == .blockedByKeyword)
    }

    @Test func appKeywordRulesOverrideTheDefaultIndependently() {
        var rules = RuleConfiguration.initial
        rules.setKeywordConfiguration(KeywordFilterConfiguration(
            enabled: true,
            rules: [KeywordFilterRule(keyword: "invoice")]
        ))
        rules.setKeywordConfiguration(
            KeywordFilterConfiguration(enabled: true, rules: [KeywordFilterRule(keyword: "shipped", mode: .allowed)]),
            forBundleID: "Com.Example.Mail"
        )

        #expect(RuleEngine.evaluate(notification(), rules: rules) == .forward)
        #expect(RuleEngine.evaluate(notification(body: "No match"), rules: rules) == .blockedByKeyword)
        #expect(RuleEngine.evaluate(notification(bundleID: "com.example.chat"), rules: rules) == .blockedByKeyword)
    }

    @Test func disabledAppKeywordRuleOverridesEnabledDefault() {
        var rules = RuleConfiguration.initial
        rules.setKeywordConfiguration(KeywordFilterConfiguration(
            enabled: true,
            rules: [KeywordFilterRule(keyword: "invoice")]
        ))
        rules.setKeywordConfiguration(
            KeywordFilterConfiguration(),
            forBundleID: "com.example.mail"
        )

        #expect(RuleEngine.evaluate(notification(), rules: rules) == .forward)
    }

    @Test func keywordAppRulesAreIndependentOfAppForwardingList() {
        var rules = RuleConfiguration.initial
        rules.setKeywordConfiguration(KeywordFilterConfiguration(
            enabled: true,
            rules: [KeywordFilterRule(keyword: "invoice", mode: .allowed)]
        ))
        rules.setKeywordConfiguration(
            KeywordFilterConfiguration(enabled: true, rules: [KeywordFilterRule(keyword: "order")]),
            forBundleID: "com.example.mail"
        )

        #expect(!rules.appBundleIDs.contains("com.example.mail"))
        #expect(RuleEngine.evaluate(notification(), rules: rules) == .blockedByKeyword)
    }

    @Test func appBlockedKeywordsOverrideDefaultAllowRule() {
        var rules = RuleConfiguration.initial
        rules.setKeywordConfiguration(KeywordFilterConfiguration(
            enabled: true,
            rules: [KeywordFilterRule(keyword: "invoice", mode: .allowed)]
        ))
        rules.setKeywordConfiguration(
            KeywordFilterConfiguration(enabled: true, rules: [KeywordFilterRule(keyword: "order")]),
            forBundleID: "com.example.mail"
        )

        #expect(RuleEngine.evaluate(notification(title: "Hello", body: "Unrelated"), rules: rules) == .forward)
        #expect(RuleEngine.evaluate(notification(title: "Hello", body: "Order update"), rules: rules) == .blockedByKeyword)
        #expect(RuleEngine.evaluate(notification(bundleID: "com.example.chat"), rules: rules) == .forward)
    }

    @Test func addingKeywordAppStartsDisabledAndRemovingItRestoresDefault() {
        var rules = RuleConfiguration.initial
        rules.setKeywordConfiguration(KeywordFilterConfiguration(
            enabled: true,
            rules: [KeywordFilterRule(keyword: "invoice")]
        ))
        rules.addKeywordApp(bundleID: "com.example.mail")

        #expect(rules.keywordAppBundleIDs == ["com.example.mail"])
        #expect(rules.keywordConfiguration(forBundleID: "com.example.mail") == KeywordFilterConfiguration())
        #expect(RuleEngine.evaluate(notification(), rules: rules) == .forward)

        rules.removeKeywordApp(bundleID: "com.example.mail")
        #expect(rules.keywordAppBundleIDs.isEmpty)
        #expect(RuleEngine.evaluate(notification(), rules: rules) == .blockedByKeyword)
    }

    @Test func excludedKeywordsTakePrecedenceRegardlessOfRuleOrder() {
        var rules = RuleConfiguration.initial
        let includeRule = KeywordFilterRule(keyword: "invoice", mode: .allowed)
        let excludeRule = KeywordFilterRule(keyword: "order", mode: .blocked)
        for keywordRules in [[includeRule, excludeRule], [excludeRule, includeRule]] {
            rules.setKeywordConfiguration(KeywordFilterConfiguration(enabled: true, rules: keywordRules))
            #expect(RuleEngine.evaluate(notification(), rules: rules) == .blockedByKeyword)
        }
    }

    @Test func unmatchedNotificationIsBlockedWhenAnyAllowRuleExists() {
        var rules = RuleConfiguration.initial
        rules.setKeywordConfiguration(KeywordFilterConfiguration(
            enabled: true,
            rules: [KeywordFilterRule(keyword: "invoice", mode: .allowed)]
        ))
        #expect(RuleEngine.evaluate(notification(title: "Hello", body: "Unrelated"), rules: rules) == .blockedByKeyword)
    }

    @Test func appKeywordRulesAreBackwardCompatibleAndRoundTrip() throws {
        let legacy = Data("""
        {"appMode":"allExceptBlocked","appBundleIDs":[],"keywordFilteringEnabled":true,"keywordMode":"blocked","keywords":["invoice"],"updatedAt":"2025-01-01T00:00:00Z"}
        """.utf8)
        let decoded = try JSONDecoder.notiForward.decode(RuleConfiguration.self, from: legacy)
        #expect(decoded.appKeywordRules.isEmpty)
        #expect(decoded.keywordConfiguration().enabled)
        #expect(decoded.keywordConfiguration().rules.map(\.keyword) == ["invoice"])
        #expect(decoded.keywordConfiguration().rules.map(\.mode) == [.blocked])

        var updated = decoded
        updated.setKeywordConfiguration(
            KeywordFilterConfiguration(
                enabled: true,
                rules: [KeywordFilterRule(keyword: "shipped", mode: .allowed)]
            ),
            forBundleID: "com.example.mail"
        )
        let encoded = try JSONEncoder.notiForward.encode(updated)
        #expect(try JSONDecoder.notiForward.decode(RuleConfiguration.self, from: encoded) == updated)
    }

    @Test func legacyPerAppKeywordStrategyMigratesToEachKeyword() throws {
        let legacy = Data("""
        {"appKeywordRules":{"com.example.mail":{"enabled":true,"mode":"allowed","keywords":["invoice","order"]}}}
        """.utf8)
        let decoded = try JSONDecoder.notiForward.decode(RuleConfiguration.self, from: legacy)
        let migrated = decoded.keywordConfiguration(forBundleID: "com.example.mail")
        #expect(migrated.enabled)
        #expect(migrated.rules.map(\.keyword) == ["invoice", "order"])
        #expect(migrated.rules.map(\.mode) == [.allowed, .allowed])
    }
}

@Suite struct CaptureIdentityTests {
    private func record(id: UUID = UUID(), number: Int64 = 1, body: String = "为什么") -> CapturedNotification {
        CapturedNotification(id: id, databaseID: number, sourceBundleID: "ru.keepcoder.telegram",
                             sourceAppName: "Telegram", title: "金豆", subtitle: "", body: body,
                             originalDate: Date(timeIntervalSince1970: 1_790_000_000), capturedDate: Date())
    }

    @Test func reusedAndLowerRecordNumbersAreNewNotifications() {
        let old = record(number: 7573)
        let reused = record(number: 7573)
        let lower = record(number: 7567)
        let seen: Set<String> = [old.captureSignature]
        #expect(!seen.contains(reused.captureSignature))
        #expect(!seen.contains(lower.captureSignature))
    }

    @Test func rereadIsStableButContentUpdateIsNew() {
        let id = UUID()
        #expect(record(id: id).captureSignature == record(id: id).captureSignature)
        #expect(record(id: id).captureSignature != record(id: id, body: "新消息").captureSignature)
    }

    @Test func screenshotRulesAllowChineseNotificationAndDeduplicateApps() throws {
        let data = Data("""
        {"appMode":"onlyAllowed","appBundleIDs":["ru.keepcoder.Telegram","ru.keepcoder.telegram"],"appKeywordRules":{"ru.keepcoder.telegram":{"enabled":true,"keywords":["test","started"],"mode":"blocked"}}}
        """.utf8)
        let rules = try JSONDecoder.notiForward.decode(RuleConfiguration.self, from: data)
        #expect(rules.appBundleIDs == ["ru.keepcoder.telegram"])
        #expect(RuleEngine.evaluate(record(), rules: rules) == .forward)
    }

    @Test func recentSourceAliasesMergeAndOlderHistoryCannotMoveLastSeenBackwards() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try LocalStore(databaseURL: dir.appendingPathComponent("store.sqlite"))
        let newer = record()
        let older = CapturedNotification(id: UUID(), databaseID: 0, sourceBundleID: "ru.keepcoder.Telegram",
                                         sourceAppName: "Telegram", title: "", subtitle: "", body: "",
                                         originalDate: newer.originalDate.addingTimeInterval(-3600), capturedDate: Date())
        try await store.recordRecentSources(from: [newer, older])
        let sources = try await store.recentSources()
        #expect(sources.count == 1)
        #expect(sources.first?.lastSeenAt == newer.originalDate)
    }

    @Test func snapshotSurvivesReopeningAndDistinguishesEmptyBaseline() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("store.sqlite")
        let store = try LocalStore(databaseURL: url)
        #expect(try await store.captureSnapshot() == nil)
        try await store.saveCaptureSnapshot([])
        #expect(try await store.captureSnapshot() == [])
        let signatures: Set<String> = [record().captureSignature]
        try await store.saveCaptureSnapshot(signatures)
        let reopened = try LocalStore(databaseURL: url)
        #expect(try await reopened.captureSnapshot() == signatures)
    }
}
