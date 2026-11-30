import Foundation

enum RuleEngine {
    static func evaluate(
        _ notification: CapturedNotification,
        rules: RuleConfiguration,
        ownBundleID: String = "com.ct106.notiforward"
    ) -> ForwardDecision {
        // The notification database stores bundle IDs lowercased (ru.keepcoder.telegram), while
        // apps picked in Settings keep their real case (ru.keepcoder.Telegram).
        let bundleID = notification.sourceBundleID.lowercased()
        let ownBundleID = ownBundleID.lowercased()
        if bundleID == ownBundleID || bundleID.hasPrefix(ownBundleID + ".") {
            return .blockedSelf
        }

        let isListed = rules.appBundleIDs.contains { $0.lowercased() == bundleID }
        switch rules.appMode {
        case .allExceptBlocked where isListed:
            return .blockedByApp
        case .onlyAllowed where !isListed:
            return .blockedByApp
        default:
            break
        }

        let keywordConfiguration = rules.keywordConfiguration(forBundleID: bundleID)
        guard keywordConfiguration.enabled else { return .forward }
        let searchable = [notification.title, notification.subtitle, notification.body]
            .joined(separator: "\n")
        let keywordRules = keywordConfiguration.rules.filter {
            !$0.keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        func matches(_ rule: KeywordFilterRule) -> Bool {
            searchable.localizedCaseInsensitiveContains(rule.keyword.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        if keywordRules.contains(where: { $0.mode == .blocked && matches($0) }) {
            return .blockedByKeyword
        }
        let includedRules = keywordRules.filter { $0.mode == .allowed }
        if !includedRules.isEmpty && !includedRules.contains(where: matches) {
            return .blockedByKeyword
        }
        return .forward
    }
}

