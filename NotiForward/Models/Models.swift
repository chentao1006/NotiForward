import Foundation
import CryptoKit

enum AppFilterMode: String, Codable, CaseIterable, Sendable {
    case allExceptBlocked
    case onlyAllowed
}
enum KeywordFilterMode: String, Codable, CaseIterable, Sendable {
    case blocked
    case allowed
}

struct KeywordFilterRule: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var keyword: String
    var mode: KeywordFilterMode = .blocked

    private enum CodingKeys: String, CodingKey {
        case id, keyword, mode
    }

    init(keyword: String = "", mode: KeywordFilterMode = .blocked) {
        self.keyword = keyword
        self.mode = mode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        keyword = try container.decodeIfPresent(String.self, forKey: .keyword) ?? ""
        mode = try container.decodeIfPresent(KeywordFilterMode.self, forKey: .mode) ?? .blocked
    }
}

struct KeywordFilterConfiguration: Codable, Equatable, Sendable {
    var enabled = false
    var rules: [KeywordFilterRule] = []

    private enum CodingKeys: String, CodingKey {
        case enabled, rules, mode, keywords
    }

    init(enabled: Bool = false, rules: [KeywordFilterRule] = []) {
        self.enabled = enabled
        self.rules = rules
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        if let rules = try container.decodeIfPresent([KeywordFilterRule].self, forKey: .rules) {
            self.rules = rules
        } else {
            let legacyMode = try container.decodeIfPresent(KeywordFilterMode.self, forKey: .mode) ?? .blocked
            let legacyKeywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
            rules = legacyKeywords.map { KeywordFilterRule(keyword: $0, mode: legacyMode) }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(rules, forKey: .rules)
    }
}

struct RuleConfiguration: Codable, Equatable, Sendable {
    var appMode: AppFilterMode = .allExceptBlocked
    var appBundleIDs: Set<String> = []
    var defaultKeywordConfiguration = KeywordFilterConfiguration()
    var appKeywordRules: [String: KeywordFilterConfiguration] = [:]
    var updatedAt = Date()

    static let initial = RuleConfiguration()

    var keywordAppBundleIDs: Set<String> { Set(appKeywordRules.keys) }

    init() {}

    func keywordConfiguration(forBundleID bundleID: String? = nil) -> KeywordFilterConfiguration {
        if let bundleID {
            let normalizedBundleID = bundleID.lowercased()
            if let configuration = appKeywordRules.first(where: {
                $0.key.lowercased() == normalizedBundleID
            })?.value {
                return configuration
            }
        }
        return defaultKeywordConfiguration
    }

    mutating func addKeywordApp(bundleID: String) {
        let normalizedBundleID = bundleID.lowercased()
        guard !appKeywordRules.keys.contains(where: { $0.lowercased() == normalizedBundleID }) else { return }
        appKeywordRules[bundleID] = KeywordFilterConfiguration()
    }

    mutating func removeKeywordApp(bundleID: String) {
        let normalizedBundleID = bundleID.lowercased()
        appKeywordRules = appKeywordRules.filter { $0.key.lowercased() != normalizedBundleID }
    }

    mutating func setKeywordConfiguration(_ configuration: KeywordFilterConfiguration, forBundleID bundleID: String? = nil) {
        guard let bundleID else {
            defaultKeywordConfiguration = configuration
            return
        }
        let normalizedBundleID = bundleID.lowercased()
        appKeywordRules = appKeywordRules.filter {
            $0.key.lowercased() != normalizedBundleID
        }
        appKeywordRules[bundleID] = configuration
    }

    private enum CodingKeys: String, CodingKey {
        case appMode, appBundleIDs, defaultKeywordConfiguration, keywordFilteringEnabled, keywordMode, keywords
        case appKeywordRules, updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appMode = try container.decodeIfPresent(AppFilterMode.self, forKey: .appMode) ?? .allExceptBlocked
        appBundleIDs = Set((try container.decodeIfPresent(Set<String>.self, forKey: .appBundleIDs) ?? []).map { $0.lowercased() })
        if let configuration = try container.decodeIfPresent(KeywordFilterConfiguration.self, forKey: .defaultKeywordConfiguration) {
            defaultKeywordConfiguration = configuration
        } else {
            let legacyMode = try container.decodeIfPresent(KeywordFilterMode.self, forKey: .keywordMode) ?? .blocked
            defaultKeywordConfiguration = KeywordFilterConfiguration(
                enabled: try container.decodeIfPresent(Bool.self, forKey: .keywordFilteringEnabled) ?? false,
                rules: try container.decodeIfPresent([String].self, forKey: .keywords)?.map {
                    KeywordFilterRule(keyword: $0, mode: legacyMode)
                } ?? []
            )
        }
        appKeywordRules = try container.decodeIfPresent([String: KeywordFilterConfiguration].self, forKey: .appKeywordRules) ?? [:]
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appMode, forKey: .appMode)
        try container.encode(appBundleIDs, forKey: .appBundleIDs)
        try container.encode(defaultKeywordConfiguration, forKey: .defaultKeywordConfiguration)
        try container.encode(appKeywordRules, forKey: .appKeywordRules)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}

enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case english = "en"
    case chineseSimplified = "zh-Hans"
    case chineseTraditional = "zh-Hant"
    case japanese = "ja"
    case korean = "ko"
    case german = "de"
    case french = "fr"
    case spanish = "es"
    case italian = "it"
    case portugueseBrazil = "pt-BR"

    var id: String { rawValue }
}

/// Bark interruption levels, see https://bark.day.app/#/tutorial
enum BarkLevel: String, Codable, CaseIterable, Sendable {
    case active
    case timeSensitive
    case passive
}

struct BarkConfiguration: Codable, Equatable, Identifiable, Sendable {
    static let defaultServer = "https://api.day.app"

    var id = UUID()
    var name = ""
    var serverURL = BarkConfiguration.defaultServer
    /// The key used for pushing; obtained from `/register` when the user entered a device token.
    var deviceKey = ""
    /// The APNs device token shown in the Bark app, when that is what the user entered.
    var deviceToken = ""
    var level: BarkLevel = .active
    var groupByApp = true
    var opensAppOnTap = true
    var showsAppIcon = true

    var isConfigured: Bool { !trimmedKey.isEmpty }
    var trimmedKey: String { deviceKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    var needsRegistration: Bool { !deviceToken.isEmpty && trimmedKey.isEmpty }
    /// What the user typed, for display.
    var input: String { deviceToken.isEmpty ? deviceKey : deviceToken }

    /// Accepts a device token, a bare device key, or a URL copied from the Bark app,
    /// such as `https://api.day.app/abcdef/` or `https://bark.example.com/abcdef/Hello`.
    mutating func apply(input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.isDeviceToken(trimmed) {
            if trimmed != deviceToken { deviceKey = "" }
            deviceToken = trimmed
            return
        }
        deviceToken = ""
        guard trimmed.contains("://"),
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme, let host = components.host,
              let key = components.path.split(separator: "/").first.map(String.init) else {
            deviceKey = input
            return
        }
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        origin.port = components.port
        serverURL = origin.string ?? serverURL
        deviceKey = key
    }

    /// APNs tokens are hex strings of 64 characters or more; Bark keys are short alphanumerics.
    static func isDeviceToken(_ value: String) -> Bool {
        (64...160).contains(value.count) && value.allSatisfy(\.isHexDigit)
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        serverURL = try container.decodeIfPresent(String.self, forKey: .serverURL) ?? Self.defaultServer
        deviceKey = try container.decodeIfPresent(String.self, forKey: .deviceKey) ?? ""
        deviceToken = try container.decodeIfPresent(String.self, forKey: .deviceToken) ?? ""
        if deviceToken.isEmpty, Self.isDeviceToken(deviceKey) {
            // Saved before device tokens were recognized; register it on next launch.
            deviceToken = deviceKey
            deviceKey = ""
        }
        level = try container.decodeIfPresent(BarkLevel.self, forKey: .level) ?? .active
        groupByApp = try container.decodeIfPresent(Bool.self, forKey: .groupByApp) ?? true
        opensAppOnTap = try container.decodeIfPresent(Bool.self, forKey: .opensAppOnTap) ?? true
        showsAppIcon = try container.decodeIfPresent(Bool.self, forKey: .showsAppIcon) ?? true
    }
}

struct GeneralSettings: Codable, Equatable, Sendable {
    var launchAtLogin = false
    var barkDevices: [BarkConfiguration] = []
    var language: AppLanguage = .system

    var isBarkConfigured: Bool { barkDevices.contains(where: \.isConfigured) }
    var configuredBarkDevices: [BarkConfiguration] { barkDevices.filter(\.isConfigured) }

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin, barkDevices, bark, language
    }

    init() {}

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(launchAtLogin, forKey: .launchAtLogin)
        try container.encode(barkDevices, forKey: .barkDevices)
        try container.encode(language, forKey: .language)
    }

    // Decoded field by field so settings saved by older builds keep loading.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        if let devices = try container.decodeIfPresent([BarkConfiguration].self, forKey: .barkDevices) {
            barkDevices = devices
        } else if let legacy = try container.decodeIfPresent(BarkConfiguration.self, forKey: .bark), legacy.isConfigured || legacy.needsRegistration {
            barkDevices = [legacy]
        } else {
            barkDevices = []
        }
        language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
    }
}

/// Non-Bark channels live in their own settings record. This is intentionally separate from
/// `GeneralSettings`, so adding clients can never rewrite or migrate saved Bark devices.
enum ExternalClientKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case telegram, ntfy, gotify, pushDeer, pushPlus, serverChan, pushover, webhook
    var id: String { rawValue }
    var name: String {
        switch self {
        case .telegram: return "Telegram"
        case .ntfy: return "ntfy"
        case .gotify: return "Gotify"
        case .pushDeer: return "PushDeer"
        case .pushPlus: return "PushPlus"
        case .serverChan: return "Server Chan³"
        case .pushover: return "Pushover"
        case .webhook: return "Webhook"
        }
    }
}

struct WebhookOptions: Codable, Equatable, Sendable {
    var method = "POST"
    var headers = "{}"
    var body = "{\n  \"title\": \"{{title}}\",\n  \"body\": \"{{body}}\"\n}"

    var isValid: Bool {
        guard ["GET", "POST", "PUT", "PATCH", "DELETE"].contains(method),
              let values = try? JSONSerialization.jsonObject(with: Data(headers.utf8)) as? [String: String],
              values.allSatisfy({ !$0.key.isEmpty && !$0.key.contains(where: { $0.isWhitespace || $0 == ":" }) && !$0.value.contains("\r") && !$0.value.contains("\n") }) else { return false }
        return method == "GET" || (try? JSONSerialization.jsonObject(with: Data(body.utf8))) != nil
    }
}

struct ExternalClientConfiguration: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var kind: ExternalClientKind = .webhook
    var endpoint = ""
    var token = ""
    var recipient = ""
    var enabled = true
    // Optional so configurations saved before webhook customization still decode.
    var webhook: WebhookOptions?

    init(id: UUID = UUID(), name: String = "", kind: ExternalClientKind = .webhook,
         endpoint: String? = nil, token: String = "", recipient: String = "", enabled: Bool = true) {
        self.id = id
        self.name = name
        self.kind = kind
        self.token = token
        self.recipient = recipient
        self.enabled = enabled
        self.endpoint = endpoint ?? defaultEndpoint
    }

    var isConfigured: Bool {
        guard enabled else { return false }
        switch kind {
        case .webhook: return Self.isURL(endpoint) && (webhook ?? WebhookOptions()).isValid
        case .telegram, .pushover: return !token.trimmed.isEmpty && !recipient.trimmed.isEmpty
        case .ntfy: return !recipient.trimmed.isEmpty
        case .gotify, .pushDeer, .pushPlus, .serverChan: return !token.trimmed.isEmpty
        }
    }

    static func isURL(_ value: String) -> Bool {
        guard let url = URL(string: value.trimmed), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return false }
        return true
    }

    var serviceURL: String {
        if !endpoint.trimmed.isEmpty { return endpoint.trimmed }
        return defaultEndpoint
    }

    var defaultEndpoint: String {
        switch kind {
        case .telegram: return "https://api.telegram.org"
        case .ntfy: return "https://ntfy.sh"
        case .pushDeer: return "https://api2.pushdeer.com/message/push"
        case .pushPlus: return "https://www.pushplus.plus/send"
        case .serverChan: return "https://sctapi.ftqq.com"
        case .pushover: return "https://api.pushover.net/1/messages.json"
        default: return ""
        }
    }
}

struct ExternalClientsSettings: Codable, Equatable, Sendable {
    /// Immutable migration copy of pre-unified Bark entries. `GeneralSettings.barkDevices`
    /// remains the source of truth until a future explicit conversion is complete.
    var barkClients: [BarkConfiguration] = []
    var clients: [ExternalClientConfiguration] = []

    init() {}
    private enum CodingKeys: String, CodingKey { case barkClients, clients }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        barkClients = try c.decodeIfPresent([BarkConfiguration].self, forKey: .barkClients) ?? []
        clients = try c.decodeIfPresent([ExternalClientConfiguration].self, forKey: .clients) ?? []
    }

    static func copyingBark(from general: GeneralSettings, into existing: ExternalClientsSettings) -> ExternalClientsSettings {
        guard existing.barkClients.isEmpty else { return existing }
        var result = existing
        result.barkClients = general.barkDevices
        return result
    }
}

/// Every receiver occupies one row, regardless of its transport.
enum ClientConfiguration: Codable, Equatable, Identifiable, Sendable {
    case bark(BarkConfiguration)
    case telegram(ExternalClientConfiguration)
    case ntfy(ExternalClientConfiguration)
    case gotify(ExternalClientConfiguration)
    case pushDeer(ExternalClientConfiguration)
    case pushPlus(ExternalClientConfiguration)
    case serverChan(ExternalClientConfiguration)
    case pushover(ExternalClientConfiguration)
    case webhook(ExternalClientConfiguration)

    var id: UUID {
        switch self {
        case .bark(let value): return value.id
        case .telegram(let value), .ntfy(let value), .gotify(let value),
             .pushDeer(let value), .pushPlus(let value), .serverChan(let value),
             .pushover(let value), .webhook(let value): return value.id
        }
    }
}

/// Shared routing rule: never deliver a notification back to its originating service.
/// Match identifiers/name aliases, not notification text (which can mention unrelated services).
extension ClientConfiguration {
    func acceptsSource(_ notification: CapturedNotification) -> Bool {
        // This is the same source name used before “ · ” in the delivered message title.
        // Compare it directly with the selected channel before consulting identifier aliases.
        let sourceName = notification.sourceAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        if sourceName.caseInsensitiveCompare(kindName) == .orderedSame { return false }
        let service: String?
        switch self {
        case .bark: service = "bark"
        case .telegram: service = "telegram"
        case .ntfy: service = "ntfy"
        case .gotify: service = "gotify"
        case .pushDeer: service = "pushdeer"
        case .pushPlus: service = "pushplus"
        case .serverChan: service = "serverchan"
        case .pushover: service = "pushover"
        case .webhook(let configuration):
            let host = URL(string: configuration.serviceURL)?.host?.lowercased() ?? ""
            let domains: [(String, String)] = [
                ("day.app", "bark"), ("telegram.org", "telegram"), ("ntfy.sh", "ntfy"),
                ("gotify.net", "gotify"), ("pushdeer.com", "pushdeer"),
                ("pushplus.plus", "pushplus"), ("ftqq.com", "serverchan"),
                ("pushover.net", "pushover"), ("discord.com", "discord"),
                ("discordapp.com", "discord"), ("slack.com", "slack"),
                ("weixin.qq.com", "wechat")
            ]
            service = domains.first { host == $0.0 || host.hasSuffix("." + $0.0) }?.1
        }
        guard let service else { return true } // A custom URL does not identify its receiving app.
        func normalized(_ value: String) -> String {
            value.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let aliases: [String: Set<String>] = [
            "bark": ["bark"], "telegram": ["telegram", "telegramdesktop", "telegramlite", "telegra", "telegraph"],
            "ntfy": ["ntfy"], "gotify": ["gotify"], "pushdeer": ["pushdeer"],
            "pushplus": ["pushplus", "微信", "wechat", "weixin", "xinwechat", "xin"],
            "serverchan": ["serverchan", "serverchan3", "serverchan³", "server酱", "server酱3", "方糖", "微信", "wechat", "weixin", "xinwechat", "xin"],
            "pushover": ["pushover"], "discord": ["discord"], "slack": ["slack"],
            "wechat": ["微信", "wechat", "weixin", "xinwechat", "xin"]
        ]
        let names = aliases[service] ?? [service]
        let app = normalized(notification.sourceAppName)
        let components = notification.sourceBundleID.lowercased().split(separator: ".").map { normalized(String($0)) }
        if names.contains(app) || components.contains(where: names.contains) { return false }
        // Telegram Desktop uses org.telegram.desktop; macOS Telegram uses ru.keepcoder.Telegram.
        return true
    }
}

struct ClientsSettings: Codable, Equatable, Sendable {
    var clients: [ClientConfiguration] = []

    /// Called only when the new settings record is absent. An existing empty list
    /// represents the user's deletion and must never trigger migration again.
    static func copyingLegacy(_ general: GeneralSettings) -> ClientsSettings {
        ClientsSettings(clients: general.barkDevices.map(ClientConfiguration.bark))
    }
}

extension ClientConfiguration {
    var brandIconAsset: String? {
        switch self {
        case .bark: return "ClientBark"
        case .telegram: return "ClientTelegram"
        case .ntfy: return "ClientNtfy"
        case .gotify: return "ClientGotify"
        case .pushDeer: return "ClientPushDeer"
        case .pushPlus: return "ClientPushPlus"
        case .serverChan: return "ClientServerChan"
        case .pushover: return "ClientPushover"
        case .webhook: return nil
        }
    }

    var destinationSummary: String {
        switch self {
        case .bark(let c):
            let host = URL(string: c.serverURL)?.host ?? ""
            let suffix = c.trimmedKey.isEmpty ? "" : " · ••••" + c.trimmedKey.suffix(4)
            return host + suffix
        case .telegram(let c), .ntfy(let c):
            return c.recipient
        case .gotify(let c), .pushDeer(let c), .pushPlus(let c),
             .serverChan(let c), .pushover(let c), .webhook(let c):
            return URL(string: c.serviceURL)?.host ?? ""
        }
    }
    init(_ value: ExternalClientConfiguration) {
        switch value.kind {
        case .telegram: self = .telegram(value)
        case .ntfy: self = .ntfy(value)
        case .gotify: self = .gotify(value)
        case .pushDeer: self = .pushDeer(value)
        case .pushPlus: self = .pushPlus(value)
        case .serverChan: self = .serverChan(value)
        case .pushover: self = .pushover(value)
        case .webhook: self = .webhook(value)
        }
    }
    var isConfigured: Bool {
        switch self {
        case .bark(let c): return c.isConfigured
        case .telegram(let c), .ntfy(let c), .gotify(let c), .pushDeer(let c),
             .pushPlus(let c), .serverChan(let c), .pushover(let c), .webhook(let c): return c.isConfigured
        }
    }

    var title: String {
        switch self {
        case .bark(let c): return c.name.isEmpty ? "Bark" : c.name
        case .telegram(let c), .ntfy(let c), .gotify(let c), .pushDeer(let c),
             .pushPlus(let c), .serverChan(let c), .pushover(let c), .webhook(let c):
            return c.name.isEmpty ? c.kind.name : c.name
        }
    }

    var kindName: String {
        switch self {
        case .bark: return "Bark"
        case .telegram: return "Telegram"
        case .ntfy: return "ntfy"
        case .gotify: return "Gotify"
        case .pushDeer: return "PushDeer"
        case .pushPlus: return "PushPlus"
        case .serverChan: return "Server Chan³"
        case .pushover: return "Pushover"
        case .webhook: return "Webhook"
        }
    }
}

private extension String { var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) } }

struct PendingNotification: Codable, Sendable {
    var notification: CapturedNotification
    var remainingDeviceIDs: [UUID]
    var externalDelivered = false

    private enum CodingKeys: String, CodingKey { case notification, remainingDeviceIDs, externalDelivered }
    init(notification: CapturedNotification, remainingDeviceIDs: [UUID], externalDelivered: Bool = false) { self.notification = notification; self.remainingDeviceIDs = remainingDeviceIDs; self.externalDelivered = externalDelivered }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        notification = try c.decode(CapturedNotification.self, forKey: .notification)
        remainingDeviceIDs = try c.decodeIfPresent([UUID].self, forKey: .remainingDeviceIDs) ?? []
        externalDelivered = try c.decodeIfPresent(Bool.self, forKey: .externalDelivered) ?? false
    }
}

struct CapturedNotification: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let databaseID: Int64
    let sourceBundleID: String
    let sourceAppName: String
    let title: String
    let subtitle: String
    let body: String
    let originalDate: Date
    let capturedDate: Date
    /// URL opened when the push is tapped on iPhone, built from the Mac app's URL scheme.
    var openURL: String? = nil
}

/// Stable across reads and record-number reuse, but changes when a notification is updated.
extension CapturedNotification {
    var captureSignature: String {
        let fields = [id.uuidString, sourceBundleID.lowercased(),
                      String(originalDate.timeIntervalSince1970), title, subtitle, body]
        let data = try! JSONEncoder().encode(fields)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

struct RecentNotificationSource: Identifiable, Hashable, Sendable {
    let identifier: String
    let name: String
    let lastSeenAt: Date

    var id: String { identifier }
}

enum AppURLScheme {
    /// Apps whose Mac scheme differs from the one their iPhone app registers.
    private static let overrides = [
        "com.tencent.xinwechat": "weixin",
        "com.apple.mail": "message",
        "com.apple.mobilesms": "sms",
    ]
    /// Schemes that open a browser, file or system handler rather than the app itself.
    private static let generic: Set<String> = ["http", "https", "file", "ftp", "mailto", "tel", "facetime", "webcal"]

    /// Picks the scheme most likely to open the same app on iPhone, from the Mac app's
    /// public `CFBundleURLSchemes` in declaration order.
    static func preferred(bundleID: String, schemes: [String]) -> String? {
        if let override = overrides[bundleID.lowercased()] { return override }
        let candidates = schemes.map { $0.lowercased() }.filter { !generic.contains($0) && !$0.hasPrefix("x-") }
        // Reverse-DNS schemes are usually sign-in callbacks that only the Mac app handles.
        return candidates.first { !$0.contains(".") } ?? candidates.first
    }
}

enum ForwardDecision: Equatable, Sendable {
    case forward
    case blockedByApp
    case blockedByKeyword
    case blockedSelf
}

extension JSONEncoder {
    static var notiForward: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var notiForward: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

