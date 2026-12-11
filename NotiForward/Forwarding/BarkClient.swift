import Foundation

enum BarkError: Error, LocalizedError {
    case notConfigured
    case invalidServerURL
    case invalidResponse
    case server(status: Int, message: String)
    case multipleDevices(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return L("Bark device key is not set")
        case .invalidServerURL: return L("Bark server URL is invalid")
        case .invalidResponse: return L("Bark server returned an invalid response")
        case .server(let status, let message): return "Bark \(status): \(message)"
        case .multipleDevices(let message): return message
        }
    }
}
struct BarkMessage: Encodable, Sendable {
    var title: String
    var subtitle: String
    var body: String
    var group: String?
    var url: String?
    var icon: String?

    init(title: String, subtitle: String = "", body: String, group: String? = nil, url: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.group = group
        self.url = url
    }

    init(_ notification: CapturedNotification, configuration: BarkConfiguration) {
        let app = notification.sourceAppName
        let title = notification.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = notification.body.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(
            title: title.isEmpty ? app : "\(app) · \(title)",
            subtitle: notification.subtitle,
            // Bark substitutes placeholder text for an empty body, so fall back to the title.
            body: body.isEmpty ? (title.isEmpty ? app : title) : body,
            group: configuration.groupByApp ? app : nil,
            url: configuration.opensAppOnTap ? notification.openURL : nil
        )
    }
}

struct BarkClient: Sendable {
    var session: URLSession = .shared

    /// Sends one push through `POST {server}/push`, see https://github.com/Finb/bark-server/blob/master/docs/API_V2.md
    func send(_ message: BarkMessage, configuration: BarkConfiguration) async throws {
        guard configuration.isConfigured else { throw BarkError.notConfigured }
        _ = try await post("push", configuration: configuration, body: Payload(
            deviceKey: configuration.trimmedKey,
            title: sourcedTitle(message.title),
            subtitle: message.subtitle.isEmpty ? nil : message.subtitle,
            body: message.body,
            group: message.group,
            level: configuration.level.rawValue,
            url: message.url,
            icon: message.icon
        ))
    }

    private func sourcedTitle(_ title: String) -> String {
        let computerName = Host.current().localizedName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let source = computerName.flatMap { $0.isEmpty ? nil : $0 } ?? "Mac"
        let original = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return original.isEmpty ? "[\(source)]" : "\(original)[\(source)]"
    }

    /// Exchanges an APNs device token for a device key through `POST {server}/register`,
    /// the same call the Bark app makes when it adds a server.
    func register(configuration: BarkConfiguration) async throws -> String {
        guard !configuration.deviceToken.isEmpty else { throw BarkError.notConfigured }
        let reply = try await post("register", configuration: configuration, body: ["device_token": configuration.deviceToken])
        guard let key = reply.data?.deviceKey ?? reply.data?.key, !key.isEmpty else { throw BarkError.invalidResponse }
        return key
    }

    private func post(_ path: String, configuration: BarkConfiguration, body: some Encodable) async throws -> Reply {
        let server = configuration.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = URL(string: server.isEmpty ? BarkConfiguration.defaultServer : server),
              let scheme = base.scheme, ["http", "https"].contains(scheme), base.host != nil else {
            throw BarkError.invalidServerURL
        }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BarkError.invalidResponse }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        guard (200..<300).contains(http.statusCode), let reply, reply.code == 200 else {
            let message = reply?.message ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw BarkError.server(status: reply?.code ?? http.statusCode, message: message)
        }
        return reply
    }

    private struct Payload: Encodable {
        let deviceKey: String
        let title: String
        let subtitle: String?
        let body: String
        let group: String?
        let level: String
        let url: String?
        let icon: String?

        enum CodingKeys: String, CodingKey {
            case deviceKey = "device_key"
            case title, subtitle, body, group, level, url, icon
        }
    }

    private struct Reply: Decodable {
        let code: Int
        let message: String?
        let data: Registration?
    }

    private struct Registration: Decodable {
        let key: String?
        let deviceKey: String?

        enum CodingKeys: String, CodingKey {
            case key
            case deviceKey = "device_key"
        }
    }
}

struct ClientSender: Sendable {
    var session: URLSession = .shared
    var iconHosting: AppIconHosting = .shared

    func send(_ notification: CapturedNotification, to client: ClientConfiguration) async throws {
        guard client.acceptsSource(notification) else {
            Log.forward.info("Blocked same-service delivery: \(notification.sourceBundleID, privacy: .public) → \(client.kindName, privacy: .public)")
            return
        }
        switch client {
        case .bark(let configuration):
            var message = BarkMessage(notification, configuration: configuration)
            if configuration.showsAppIcon {
                do {
                    message.icon = try await iconHosting.iconURL(for: notification.sourceBundleID)
                } catch {
                    Log.forward.error("Icon unavailable for \(notification.sourceBundleID, privacy: .public): \(String(describing: error), privacy: .public)")
                }
            }
            try await BarkClient(session: session).send(
                message, configuration: configuration)
        case .telegram(let configuration), .ntfy(let configuration),
             .gotify(let configuration), .pushDeer(let configuration),
             .pushPlus(let configuration), .serverChan(let configuration),
             .pushover(let configuration), .webhook(let configuration):
            try await ExternalClient(session: session).send(notification: notification, configuration: configuration)
        }
    }
}

struct ExternalClient: Sendable {
    var session: URLSession = .shared

    func send(notification: CapturedNotification, configuration: ExternalClientConfiguration) async throws {
        guard ClientConfiguration(configuration).acceptsSource(notification) else { return }
        let title = notification.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = title.isEmpty ? notification.sourceAppName : "\(notification.sourceAppName) · \(title)"
        let body = notification.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? resolvedTitle : notification.body
        var request = try request(configuration: configuration, title: resolvedTitle, body: body)
        request.timeoutInterval = 15
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw BarkError.invalidResponse }
    }

    func request(configuration c: ExternalClientConfiguration, title: String, body: String) throws -> URLRequest {
        func endpoint(_ value: String) throws -> URL { guard ExternalClientConfiguration.isURL(value), let url = URL(string: value) else { throw BarkError.invalidServerURL }; return url }
        func json(_ value: String, _ object: [String: Any]) throws -> URLRequest { var r = URLRequest(url: try endpoint(value)); r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.httpBody = try JSONSerialization.data(withJSONObject: object); return r }
        switch c.kind {
        case .webhook:
            let options = c.webhook ?? WebhookOptions()
            guard options.isValid else { throw CocoaError(.propertyListReadCorrupt) }
            var request = URLRequest(url: try endpoint(c.serviceURL))
            request.httpMethod = options.method
            if options.method != "GET" {
                let template = try JSONSerialization.jsonObject(with: Data(options.body.utf8))
                // Replace inside parsed string values, then serialize to escape notification text safely.
                func render(_ value: Any) -> Any {
                    if let string = value as? String {
                        let regex = try! NSRegularExpression(pattern: "\\{\\{(title|body)\\}\\}")
                        let result = NSMutableString(string: string)
                        for match in regex.matches(in: string, range: NSRange(string.startIndex..., in: string)).reversed() {
                            let key = (string as NSString).substring(with: match.range(at: 1))
                            result.replaceCharacters(in: match.range, with: key == "title" ? title : body)
                        }
                        return result as String
                    }
                    if let array = value as? [Any] { return array.map(render) }
                    if let object = value as? [String: Any] { return object.mapValues(render) }
                    return value
                }
                request.httpBody = try JSONSerialization.data(withJSONObject: render(template))
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let headers = try JSONSerialization.jsonObject(with: Data(options.headers.utf8)) as! [String: String]
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            return request
        case .telegram: return try json(c.serviceURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/bot\(c.token)/sendMessage", ["chat_id": c.recipient, "text": "\(title)\n\(body)"])
        case .ntfy:
            var r = URLRequest(url: try endpoint(c.serviceURL + "/" + c.recipient.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)); r.httpMethod = "POST"; r.setValue(title, forHTTPHeaderField: "Title"); r.httpBody = body.data(using: .utf8); if !c.token.isEmpty { r.setValue("Bearer \(c.token)", forHTTPHeaderField: "Authorization") }; return r
        case .gotify: return try json(c.serviceURL + "/message?token=\(c.token)", ["title": title, "message": body, "priority": 5])
        case .pushDeer: return try json(c.serviceURL, ["pushkey": c.token, "text": title, "desp": body])
        case .pushPlus: return try json(c.serviceURL, ["token": c.token, "title": title, "content": body])
        case .serverChan: return try json(c.serviceURL + "/\(c.token).send", ["title": title, "desp": body])
        case .pushover: return try json(c.serviceURL, ["user": c.token, "token": c.recipient, "title": title, "message": body])
        }
    }
}

