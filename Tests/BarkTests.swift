import Foundation
import Testing

@Suite struct BarkConfigurationTests {
    @Test func unifiedClientsCopyLegacyDevicesAndPreserveIdentity() throws {
        var general = GeneralSettings()
        var device = BarkConfiguration()
        device.apply(input: "migration-fixture-key")
        general.barkDevices = [device]
        let original = try JSONEncoder.notiForward.encode(general)
        let unified = ClientsSettings.copyingLegacy(general)
        #expect(unified.clients.map(\.id) == [device.id])
        #expect(try JSONEncoder.notiForward.encode(general) == original)
        let restored = try JSONDecoder.notiForward.decode(ClientsSettings.self, from: JSONEncoder.notiForward.encode(unified))
        #expect(restored == unified)
    }
    @Test(arguments: [
        ("abcDEF123", "https://api.day.app", "abcDEF123"),
        (" https://api.day.app/abcDEF123/ ", "https://api.day.app", "abcDEF123"),
        ("https://bark.example.com:8080/KEY9/Hello", "https://bark.example.com:8080", "KEY9"),
        ("http://192.168.1.2/k", "http://192.168.1.2", "k"),
    ])
    func parsesKeyOrURL(input: String, server: String, key: String) {
        var configuration = BarkConfiguration()
        configuration.apply(input: input)
        #expect(configuration.serverURL == server)
        #expect(configuration.trimmedKey == key)
        #expect(configuration.isConfigured)
    }

    @Test func recognizesDeviceTokenAndNeedsRegistration() {
        let token = String(repeating: "0123456789abcdef", count: 4)
        var configuration = BarkConfiguration()
        configuration.apply(input: "  \(token)\n")
        #expect(configuration.deviceToken == token)
        #expect(configuration.input == token)
        #expect(!configuration.isConfigured)
        #expect(configuration.needsRegistration)
        configuration.deviceKey = "registered"
        configuration.apply(input: token)
        #expect(configuration.trimmedKey == "registered", "re-entering the same token keeps its key")
        configuration.apply(input: "plainKey")
        #expect(configuration.deviceToken.isEmpty)
        #expect(configuration.trimmedKey == "plainKey")
    }

    @Test func movesTokenSavedAsKeyByOlderBuilds() throws {
        let token = String(repeating: "ab", count: 32)
        let saved = #"{"bark":{"serverURL":"https://api.day.app","deviceKey":"\#(token)"}}"#
        let settings = try JSONDecoder.notiForward.decode(GeneralSettings.self, from: Data(saved.utf8))
        #expect(settings.barkDevices.count == 1)
        #expect(settings.barkDevices[0].deviceToken == token)
        #expect(settings.barkDevices[0].needsRegistration)
    }

    @Test func emptyKeyIsNotConfigured() {
        var configuration = BarkConfiguration()
        configuration.apply(input: "   ")
        #expect(!configuration.isConfigured)
    }

    @Test func decodesSettingsSavedByOlderBuilds() throws {
        let legacy = #"{"launchAtLogin":true,"iCloudSyncEnabled":true,"retention":30,"language":"zh-Hans"}"#
        let settings = try JSONDecoder.notiForward.decode(GeneralSettings.self, from: Data(legacy.utf8))
        #expect(settings.launchAtLogin)
        #expect(settings.language == .chineseSimplified)
        #expect(settings.barkDevices.isEmpty)
    }

    @Test func migratesLegacyConfiguredDeviceAndRoundTripsMultipleDevices() throws {
        let legacy = #"{"bark":{"serverURL":"https://api.day.app","deviceKey":"first"}}"#
        var settings = try JSONDecoder.notiForward.decode(GeneralSettings.self, from: Data(legacy.utf8))
        #expect(settings.barkDevices.map(\.trimmedKey) == ["first"])
        var second = BarkConfiguration()
        second.name = "iPad"
        second.apply(input: "second")
        settings.barkDevices.append(second)
        let decoded = try JSONDecoder.notiForward.decode(GeneralSettings.self, from: JSONEncoder.notiForward.encode(settings))
        #expect(decoded.barkDevices.map(\.trimmedKey) == ["first", "second"])
        #expect(decoded.barkDevices[1].name == "iPad")
        #expect(decoded.isBarkConfigured)
    }

    @Test func externalClientsAreStoredSeparatelyFromBarkSettings() throws {
        var bark = BarkConfiguration(); bark.apply(input: "existing-bark-key")
        var general = GeneralSettings()
        general.barkDevices = [bark]
        let legacyPayload = try JSONEncoder.notiForward.encode(general)
        var external = ExternalClientsSettings()
        external.clients = [ExternalClientConfiguration(kind: .telegram, token: "bot", recipient: "chat")]
        let decoded = try JSONDecoder.notiForward.decode(ExternalClientsSettings.self, from: JSONEncoder.notiForward.encode(external))
        #expect(decoded.clients.first?.isConfigured == true)
        let unchangedGeneral = try JSONDecoder.notiForward.decode(GeneralSettings.self, from: legacyPayload)
        #expect(unchangedGeneral.barkDevices.map(\.trimmedKey) == ["existing-bark-key"])
    }

    @Test func copiesLegacyBarkDevicesWithoutMutatingTheirSource() {
        var general = GeneralSettings()
        var device = BarkConfiguration(); device.apply(input: "copied-bark-key")
        general.barkDevices = [device]
        let copied = ExternalClientsSettings.copyingBark(from: general, into: ExternalClientsSettings())
        #expect(copied.barkClients.map(\.trimmedKey) == ["copied-bark-key"])
        #expect(general.barkDevices.map(\.trimmedKey) == ["copied-bark-key"])
    }
}
@Suite struct BarkMessageTests {
    private func notification(title: String = "", subtitle: String = "", body: String = "") -> CapturedNotification {
        CapturedNotification(id: UUID(), databaseID: 1, sourceBundleID: "com.example.chat", sourceAppName: "Chat",
                             title: title, subtitle: subtitle, body: body, originalDate: Date(), capturedDate: Date())
    }

    @Test func prefixesTitleWithAppAndGroupsByApp() {
        let message = BarkMessage(notification(title: "Alice", subtitle: "Team", body: "Hi"), configuration: BarkConfiguration())
        #expect(message.title == "Chat · Alice")
        #expect(message.subtitle == "Team")
        #expect(message.body == "Hi")
        #expect(message.group == "Chat")
    }

    @Test func carriesOpenURLUnlessDisabled() {
        var source = notification(title: "Alice", body: "Hi")
        source.openURL = "tg://"
        var configuration = BarkConfiguration()
        #expect(BarkMessage(source, configuration: configuration).url == "tg://")
        configuration.opensAppOnTap = false
        #expect(BarkMessage(source, configuration: configuration).url == nil)
    }

    @Test(arguments: [
        ("ru.keepcoder.Telegram", ["tg", "telegram", "ton", "tc"], "tg"),
        ("com.tencent.xinWeChat", ["xweixin", "weixin", "wechat"], "weixin"),
        ("com.microsoft.edgemac", ["http", "https", "microsoft-edge", "file"], "microsoft-edge"),
        ("com.example.app", ["com.example.app.oauth", "example"], "example"),
        ("com.example.none", ["https"], nil),
    ] as [(String, [String], String?)])
    func picksIPhoneFriendlyScheme(bundleID: String, schemes: [String], expected: String?) {
        #expect(AppURLScheme.preferred(bundleID: bundleID, schemes: schemes) == expected)
    }

    @Test func fallsBackWhenFieldsAreEmpty() {
        var configuration = BarkConfiguration()
        configuration.groupByApp = false
        #expect(BarkMessage(notification(title: "Done"), configuration: configuration).body == "Done")
        let bare = BarkMessage(notification(), configuration: configuration)
        #expect(bare.title == "Chat")
        #expect(bare.body == "Chat")
        #expect(bare.group == nil)
    }
}

/// Serves canned responses and records requests for `BarkClient`.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var response: (status: Int, body: String) = (200, #"{"code":200,"message":"success"}"#)
    nonisolated(unsafe) static var searchBody: String?
    nonisolated(unsafe) static var lookupBody: String?
    nonisolated(unsafe) static var lastRequest: URLRequest?
    nonisolated(unsafe) static var lastBody: [String: Any] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            Self.lastBody = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        }
        let body = request.url?.host == "itunes.apple.com" ? ((request.url?.path == "/search" ? Self.searchBody : Self.lookupBody) ?? #"{"results":[]}"#) : Self.response.body
        let http = HTTPURLResponse(url: request.url!, statusCode: Self.response.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized) struct BarkClientTests {
    private let client: BarkClient = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return BarkClient(session: URLSession(configuration: configuration))
    }()

    private var configuration: BarkConfiguration {
        var configuration = BarkConfiguration()
        configuration.apply(input: "https://bark.example.com/KEY123/")
        configuration.level = .timeSensitive
        return configuration
    }

    @Test func postsJSONToPushEndpoint() async throws {
        StubURLProtocol.response = (200, #"{"code":200,"message":"success"}"#)
        try await client.send(BarkMessage(title: "T", body: "B", group: "G"), configuration: configuration)
        #expect(StubURLProtocol.lastRequest?.url?.absoluteString == "https://bark.example.com/push")
        #expect(StubURLProtocol.lastRequest?.httpMethod == "POST")
        #expect(StubURLProtocol.lastBody["device_key"] as? String == "KEY123")
        let sentTitle = StubURLProtocol.lastBody["title"] as? String
        #expect(sentTitle?.hasPrefix("T[") == true)
        #expect(sentTitle?.hasSuffix("]") == true)
        #expect(StubURLProtocol.lastBody["body"] as? String == "B")
        #expect(StubURLProtocol.lastBody["group"] as? String == "G")
        #expect(StubURLProtocol.lastBody["level"] as? String == "timeSensitive")
        #expect(StubURLProtocol.lastBody["subtitle"] == nil)
        #expect(StubURLProtocol.lastBody["url"] == nil)
    }

    @Test func senderAddsAppIconWhenEnabledAndOmitsItWhenDisabled() async throws {
        StubURLProtocol.response = (200, #"{"code":200,"message":"success"}"#)
        StubURLProtocol.lookupBody = #"{"results":[{"artworkUrl512":"https://example.com/icon.png"}]}"#
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)
        let iconSessionConfiguration = URLSessionConfiguration.ephemeral
        iconSessionConfiguration.protocolClasses = [IconHostingStub.self]
        IconHostingStub.requests = []
        IconHostingStub.headStatus = 404
        IconHostingStub.headTimesOut = false
        IconHostingStub.invalidETag = false
        IconHostingStub.uploadStatus = 200
        IconHostingStub.publicStatus = 200
        IconHostingStub.corruptDownload = false
        let hosting = AppIconHosting(session: URLSession(configuration: iconSessionConfiguration),
                                     image: { _ in Data([1, 2, 3]) }, cacheURL: nil)
        let sender = ClientSender(session: session, iconHosting: hosting)
        let notification = CapturedNotification(
            id: UUID(), databaseID: 1, sourceBundleID: "com.example.chat", sourceAppName: "Chat",
            title: "Title", subtitle: "", body: "Body", originalDate: Date(), capturedDate: Date()
        )
        var bark = configuration

        try await sender.send(notification, to: .bark(bark))
        #expect((StubURLProtocol.lastBody["icon"] as? String)?.hasPrefix(AppIconHosting.serviceURL + "/icons/") == true)
        #expect(IconHostingStub.requests.count == 3)

        bark.showsAppIcon = false
        try await sender.send(notification, to: .bark(bark))
        #expect(StubURLProtocol.lastBody["icon"] == nil)
        #expect(IconHostingStub.requests.count == 3)
        StubURLProtocol.lookupBody = nil
    }

    @Test func resolvesUnmappedDesktopAppByNameAndCachesResult() async {
        StubURLProtocol.response = (200, "")
        StubURLProtocol.lookupBody = #"{"results":[]}"#
        StubURLProtocol.searchBody = #"{"results":[{"trackName":"Unrelated","artworkUrl512":"https://example.com/wrong.png"},{"trackName":"Example Chat","bundleId":"net.mobile.chat","artworkUrl512":"https://example.com/chat.png"}]}"#
        defer { StubURLProtocol.lookupBody = nil; StubURLProtocol.searchBody = nil }
        let lookup = AppIconLookup(session: client.session)
        #expect(await lookup.iconURL(for: "org.desktop.chat", appName: "Example Chat") == "https://example.com/chat.png")
        #expect(StubURLProtocol.lastRequest?.url?.path == "/search")
        StubURLProtocol.searchBody = nil
        #expect(await lookup.iconURL(for: "org.desktop.chat", appName: "Example Chat") == "https://example.com/chat.png")
    }

    @Test func rejectsUnrelatedAndAmbiguousSearchResultsAndRetriesMissingIcons() async {
        StubURLProtocol.response = (200, "")
        StubURLProtocol.lookupBody = nil
        StubURLProtocol.searchBody = #"{"results":[{"trackName":"Other","artworkUrl512":"https://example.com/wrong.png"}]}"#
        defer { StubURLProtocol.lookupBody = nil; StubURLProtocol.searchBody = nil }
        let lookup = AppIconLookup(session: client.session)
        #expect(await lookup.iconURL(for: "org.desktop.chat", appName: "Chat") == nil)
        StubURLProtocol.searchBody = #"{"results":[{"trackName":"Chat","artworkUrl512":"https://example.com/one.png"},{"trackName":"Chat","artworkUrl512":"https://example.com/two.png"}]}"#
        #expect(await lookup.iconURL(for: "org.desktop.chat", appName: "Chat") == nil)
        StubURLProtocol.searchBody = #"{"results":[{"trackName":"Chat","artworkUrl512":"https://example.com/correct.png"}]}"#
        #expect(await lookup.iconURL(for: "org.desktop.chat", appName: "Chat") == "https://example.com/correct.png")
    }

    @Test func registersDeviceTokenForKey() async throws {
        StubURLProtocol.response = (200, #"{"code":200,"message":"success","data":{"key":"NEWKEY","device_key":"NEWKEY","device_token":"t"}}"#)
        var configuration = BarkConfiguration()
        configuration.apply(input: String(repeating: "ab", count: 32))
        let key = try await client.register(configuration: configuration)
        #expect(key == "NEWKEY")
        #expect(StubURLProtocol.lastRequest?.url?.absoluteString == "https://api.day.app/register")
        #expect(StubURLProtocol.lastBody["device_token"] as? String == String(repeating: "ab", count: 32))
    }

    @Test func surfacesServerErrors() async {
        StubURLProtocol.response = (400, #"{"code":400,"message":"failed to get device token"}"#)
        await #expect {
            try await client.send(BarkMessage(title: "T", body: "B"), configuration: configuration)
        } throws: { error in
            guard case BarkError.server(400, "failed to get device token") = error else { return false }
            return true
        }
    }

    @Test func rejectsMissingKeyAndBadServer() async {
        await #expect(throws: BarkError.self) {
            try await client.send(BarkMessage(title: "T", body: "B"), configuration: BarkConfiguration())
        }
        var bad = configuration
        bad.serverURL = "ftp://example.com"
        await #expect(throws: BarkError.self) {
            try await client.send(BarkMessage(title: "T", body: "B"), configuration: bad)
        }
    }
}


@Suite struct WebhookConfigurationTests {
    @Test func legacyConfigurationStillLoads() throws {
        let original = ExternalClientConfiguration(kind: .webhook, endpoint: "https://example.com/hook")
        let data = try JSONEncoder().encode(original)
        let restored = try JSONDecoder().decode(ExternalClientConfiguration.self, from: data)
        #expect(restored.webhook == nil)
        #expect(restored.isConfigured)
    }

    @Test func customPayloadEscapesValuesWithoutRecursiveSubstitution() throws {
        var c = ExternalClientConfiguration(kind: .webhook, endpoint: "https://example.com/hook?key=abc")
        c.webhook = WebhookOptions(method: "PUT", headers: #"{"Authorization":"Bearer test"}"#,
            body: #"{"text":"{{title}}: {{body}}","nested":[{"value":"{{body}}"}],"count":2}"#)
        let request = try ExternalClient().request(configuration: c, title: "A {{body}}", body: "quoted \"text\"\nnext")
        #expect(request.httpMethod == "PUT")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test")
        let object = try JSONSerialization.jsonObject(with: #require(request.httpBody)) as! [String: Any]
        #expect(object["text"] as? String == "A {{body}}: quoted \"text\"\nnext")
        #expect((object["nested"] as? [[String: String]])?.first?["value"] == "quoted \"text\"\nnext")
        let restored = try JSONDecoder().decode(ExternalClientConfiguration.self, from: JSONEncoder().encode(c))
        #expect(restored == c)
    }

    @Test func getOmitsBodyAndInvalidJSONIsRejected() throws {
        var c = ExternalClientConfiguration(kind: .webhook, endpoint: "https://example.com/hook")
        c.webhook = WebhookOptions(method: "GET", headers: "{}", body: "invalid")
        #expect(try ExternalClient().request(configuration: c, title: "T", body: "B").httpBody == nil)
        c.webhook?.method = "POST"
        #expect(!c.isConfigured)
        #expect(throws: (any Error).self) { try ExternalClient().request(configuration: c, title: "T", body: "B") }
        c.webhook = WebhookOptions(method: "POST", headers: #"{"Authorization":12}"#)
        #expect(!c.isConfigured)
    }
}

final class IconHostingStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var png = Data([1, 2, 3])
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var headStatus = 404
    nonisolated(unsafe) static var headTimesOut = false
    nonisolated(unsafe) static var invalidETag = false
    nonisolated(unsafe) static var uploadStatus = 200
    nonisolated(unsafe) static var publicStatus = 200
    nonisolated(unsafe) static var corruptDownload = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let upload = request.httpMethod == "PUT"
        if request.httpMethod == "HEAD" {
            if Self.headTimesOut {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            let hash = Self.invalidETag ? "wrong" : request.url!.deletingPathExtension().lastPathComponent
            let response = HTTPURLResponse(url: request.url!, statusCode: Self.headStatus, httpVersion: nil,
                                           headerFields: ["ETag": "\"\(hash)\"", "Content-Type": "image/png"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: upload ? Self.uploadStatus : Self.publicStatus,
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let data = upload ? Data(#"{"url":"https://attacker.example/wrong.png"}"#.utf8)
            : (Self.corruptDownload ? Data("wrong".utf8) : Self.png)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension BarkClientTests {
    private func host(cacheURL: URL? = nil, now: @escaping @Sendable () -> Date = { Date() },
                      image: @escaping @Sendable (String) async -> Data? = { _ in Data([1, 2, 3]) }) -> AppIconHosting {
        IconHostingStub.requests = []
        IconHostingStub.headStatus = 404
        IconHostingStub.headTimesOut = false
        IconHostingStub.invalidETag = false
        IconHostingStub.uploadStatus = 200
        IconHostingStub.publicStatus = 200
        IconHostingStub.corruptDownload = false
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [IconHostingStub.self]
        return AppIconHosting(session: URLSession(configuration: configuration), image: image,
                              now: now, cacheURL: cacheURL)
    }

    @Test func uploadsByContentHashVerifiesAnonymousDownloadAndCoalescesRequests() async throws {
        let hosting = host()
        async let first = hosting.iconURL(for: "app.one", endpoint: "https://icons.example")
        async let second = hosting.iconURL(for: "app.two", endpoint: "https://icons.example/")
        let (a, b) = try await (first, second)
        #expect(a == b)
        #expect(a.hasPrefix("https://icons.example/icons/"))
        #expect(a.hasSuffix(".png"))
        #expect(!a.contains("app.one"))
        #expect(IconHostingStub.requests.map(\.httpMethod) == ["HEAD", "PUT", "GET"])
        #expect(IconHostingStub.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(IconHostingStub.requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(try await hosting.iconURL(for: "app.one", endpoint: "https://icons.example") == a)
        #expect(IconHostingStub.requests.count == 3)
    }

    @Test func cacheSurvivesRestartButRefreshesAfterExpiryAndSeparatesHosts() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("cache.json")
        let hosting = host(cacheURL: url, now: { Date(timeIntervalSince1970: 100) })
        let original = try await hosting.iconURL(for: "app", endpoint: "https://icons.example")
        let restored = host(cacheURL: url, now: { Date(timeIntervalSince1970: 101) })
        #expect(try await restored.iconURL(for: "app", endpoint: "https://icons.example") == original)
        #expect(IconHostingStub.requests.isEmpty)
        _ = try await restored.iconURL(for: "app", endpoint: "https://other.example")
        #expect(IconHostingStub.requests.count == 3)
        let expired = host(cacheURL: url, now: { Date(timeIntervalSince1970: 100_000) })
        IconHostingStub.headStatus = 200
        _ = try await expired.iconURL(for: "app", endpoint: "https://icons.example")
        #expect(IconHostingStub.requests.map(\.httpMethod) == ["HEAD"])
    }

    @Test(arguments: [404, 503])
    func iconServiceFailuresDoNotBlockNotificationDelivery(status: Int) async throws {
        let hosting = host()
        IconHostingStub.headStatus = status
        IconHostingStub.uploadStatus = 500
        StubURLProtocol.response = (200, #"{"code":200}"#)
        let sender = ClientSender(session: client.session, iconHosting: hosting)
        let notification = CapturedNotification(
            id: UUID(), databaseID: 1, sourceBundleID: "com.example.chat", sourceAppName: "Chat",
            title: "Title", subtitle: "", body: "Body", originalDate: Date(), capturedDate: Date())
        try await sender.send(notification, to: .bark(configuration))
        #expect(StubURLProtocol.lastRequest?.url?.path == "/push")
        #expect(StubURLProtocol.lastBody["body"] as? String == "Body")
        #expect(StubURLProtocol.lastBody["icon"] == nil)

        // Delivery errors still reach the UI; only optional icon errors are suppressed.
        StubURLProtocol.response = (500, #"{"code":500,"message":"delivery failed"}"#)
        await #expect(throws: BarkError.self) {
            try await sender.send(notification, to: .bark(configuration))
        }
    }

    @Test func anotherUserReusesExistingRemoteIconWithoutUploadingOrDownloading() async throws {
        let firstUser = host()
        let published = try await firstUser.iconURL(for: "app", endpoint: "https://icons.example")
        #expect(IconHostingStub.requests.map(\.httpMethod) == ["HEAD", "PUT", "GET"])
        // A separate instance with no disk cache represents a new installation/user.
        let secondUser = host()
        IconHostingStub.headStatus = 200
        async let a = secondUser.iconURL(for: "app", endpoint: "https://icons.example")
        async let b = secondUser.iconURL(for: "app", endpoint: "https://icons.example")
        let (first, second) = try await (a, b)
        #expect(first == published)
        #expect(second == published)
        #expect(IconHostingStub.requests.map(\.httpMethod) == ["HEAD"])
        #expect(IconHostingStub.requests.first?.httpBody == nil)
    }

    @Test(arguments: [403, 429, 500, 503])
    func failedExistenceChecksNeverTriggerUploads(status: Int) async {
        let hosting = host()
        IconHostingStub.headStatus = status
        await #expect(throws: IconHostingError.self) {
            try await hosting.iconURL(for: "app", endpoint: "https://icons.example")
        }
        #expect(IconHostingStub.requests.map(\.httpMethod) == ["HEAD"])
    }

    @Test func timeoutAndInvalidMetadataNeverTriggerUploadsAndRemainRetryable() async throws {
        let hosting = host()
        IconHostingStub.headTimesOut = true
        await #expect(throws: URLError.self) {
            try await hosting.iconURL(for: "app", endpoint: "https://icons.example")
        }
        IconHostingStub.headTimesOut = false
        IconHostingStub.headStatus = 200
        IconHostingStub.invalidETag = true
        await #expect(throws: IconHostingError.self) {
            try await hosting.iconURL(for: "app", endpoint: "https://icons.example")
        }
        IconHostingStub.invalidETag = false
        _ = try await hosting.iconURL(for: "app", endpoint: "https://icons.example")
        #expect(IconHostingStub.requests.map(\.httpMethod) == ["HEAD", "HEAD", "HEAD"])
    }

    @Test func uploadFailuresAndInvalidDownloadsAreNotCached() async throws {
        let hosting = host()
        IconHostingStub.uploadStatus = 401
        await #expect(throws: IconHostingError.self) {
            try await hosting.iconURL(for: "app", endpoint: "https://icons.example")
        }
        IconHostingStub.uploadStatus = 200
        IconHostingStub.corruptDownload = true
        await #expect(throws: IconHostingError.self) {
            try await hosting.iconURL(for: "app", endpoint: "https://icons.example")
        }
        IconHostingStub.corruptDownload = false
        #expect(try await hosting.iconURL(for: "app", endpoint: "https://icons.example") != "")
        #expect(IconHostingStub.requests.filter { $0.httpMethod == "PUT" }.count == 3)
    }

    @Test func missingLocalIconDoesNotUploadAndOldSettingsRemainCompatible() async throws {
        let hosting = host(image: { _ in nil })
        await #expect(throws: IconHostingError.self) {
            try await hosting.iconURL(for: "missing.app", endpoint: "https://icons.example")
        }
        #expect(IconHostingStub.requests.isEmpty)
        let old = try JSONDecoder().decode(BarkConfiguration.self, from: Data("{}".utf8))
        let legacy = try JSONDecoder().decode(BarkConfiguration.self, from: Data(#"{"iconHostingURL":"https://old.example"}"#.utf8))
        #expect(legacy.showsAppIcon == old.showsAppIcon)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any]
        #expect(encoded?["iconHostingURL"] == nil)
    }

    @Test(arguments: ["http://icons.example", "https://user:secret@icons.example", "https://icons.example/path", "https://icons.example?token=secret", "https://icons.example#fragment"])
    func rejectsUnsafeEndpoints(_ value: String) {
        #expect(throws: IconHostingError.self) { try AppIconHosting.endpoint(value) }
    }
}
