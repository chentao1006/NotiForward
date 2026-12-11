import Foundation
import AppKit
import CryptoKit

/// Resolves public artwork URLs for Bark without maintaining per-app mappings.
actor AppIconLookup {
    static let shared = AppIconLookup()

    private let session: URLSession
    private var cache: [String: String] = [:]

    init(session: URLSession = .shared) {
        self.session = session
    }

    func iconURL(for bundleID: String, appName: String) async -> String? {
        let key = bundleID + "\n" + appName
        if let cached = cache[key] { return cached }

        // Desktop and mobile bundle IDs often differ. Try the exact identity first,
        // then search both stores using the captured application name.
        for entity in ["macSoftware", "software"] {
            if let apps = await query("lookup", item: URLQueryItem(name: "bundleId", value: bundleID), entity: entity),
               let icon = apps.first?.icon {
                cache[key] = icon
                return icon
            }
        }
        let name = Self.normalized(appName)
        if !name.isEmpty, name != Self.normalized(bundleID) {
            for entity in ["macSoftware", "software"] {
                guard let apps = await query("search", item: URLQueryItem(name: "term", value: appName), entity: entity) else { continue }
                // Never use the first search hit blindly: unrelated apps can rank first.
                let matches = apps.filter { Self.normalized($0.trackName ?? "") == name && $0.icon != nil }
                let exact = matches.first { $0.bundleId?.lowercased() == bundleID.lowercased() }
                if let icon = (exact ?? (matches.count == 1 ? matches.first : nil))?.icon {
                    cache[key] = icon
                    return icon
                }
            }
        }
        // Do not permanently cache missing results or transient failures.
        Log.forward.info("No public icon found for \(bundleID, privacy: .public)")
        return nil
    }

    private static func normalized(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    private func query(_ endpoint: String, item: URLQueryItem, entity: String) async -> [App]? {
        var components = URLComponents(string: "https://itunes.apple.com/\(endpoint)")!
        components.queryItems = [item, URLQueryItem(name: "entity", value: entity), URLQueryItem(name: "limit", value: "25")]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 5
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        return reply.results
    }

    private struct Reply: Decodable {
        let results: [App]
    }

    private struct App: Decodable {
        let bundleId: String?
        let trackName: String?
        let artworkUrl512: String?
        let artworkUrl100: String?

        var icon: String? {
            [artworkUrl512, artworkUrl100].compactMap { $0 }.first {
                guard let url = URL(string: $0) else { return false }
                return url.scheme == "https" && url.host != nil
            }
        }
    }
}

/// Local icons use the built-in service without user configuration.
/// The public URLs contain image hashes, never bundle IDs or notification contents.
actor AppIconHosting {
    static let shared = AppIconHosting()
    static let serviceURL = "https://notiforward-icons.ct106.workers.dev"
    private let session: URLSession
    private let image: @Sendable (String) async -> Data?
    private let now: @Sendable () -> Date
    private let cacheURL: URL?
    private var cache: [String: Entry]
    private var uploads: [String: Task<String, Error>] = [:]

    private struct Entry: Codable {
        let url: String
        let expires: Date
    }

    init(session: URLSession = .shared,
         image: @escaping @Sendable (String) async -> Data? = { await LocalAppIcon.png(bundleID: $0) },
         now: @escaping @Sendable () -> Date = { Date() },
         cacheURL: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("NotiForward/icon-urls.json")) {
        self.session = session
        self.image = image
        self.now = now
        self.cacheURL = cacheURL
        self.cache = cacheURL.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    static func endpoint(_ value: String) throws -> URL {
        guard let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, ["", "/"].contains(url.path) else {
            throw IconHostingError.invalidEndpoint
        }
        return url.appendingPathComponent("")
    }

    func iconURL(for bundleID: String, endpoint value: String = AppIconHosting.serviceURL) async throws -> String {
        let endpoint = try Self.endpoint(value)
        guard let png = await image(bundleID), !png.isEmpty, png.count <= 256 * 1024 else {
            throw IconHostingError.missingLocalIcon
        }
        let hash = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        let url = endpoint.appendingPathComponent("icons/\(hash).png")
        let key = url.absoluteString
        if let entry = cache[key], entry.expires > now(), entry.url == key { return entry.url }
        if let upload = uploads[key] { return try await upload.value }
        let upload = Task { [session] in
            // Other users may already have published these exact bytes. A cache miss
            // on this Mac is not evidence that the shared object needs uploading.
            var probe = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            probe.httpMethod = "HEAD"
            probe.timeoutInterval = 5
            let (_, probeResponse) = try await session.data(for: probe, delegate: IconHostingRedirectPolicy())
            guard let existing = probeResponse as? HTTPURLResponse else {
                throw IconHostingError.publicDownloadFailed
            }
            if existing.statusCode == 200 {
                guard existing.value(forHTTPHeaderField: "ETag") == "\"\(hash)\"",
                      existing.mimeType == "image/png" else {
                    throw IconHostingError.publicDownloadFailed
                }
                return key
            }
            // Failures and throttling must never be mistaken for a missing icon.
            guard existing.statusCode == 404 else { throw IconHostingError.publicDownloadFailed }
            var request = URLRequest(url: url)
            request.httpMethod = "PUT"
            request.timeoutInterval = 10
            request.httpBody = png
            request.setValue("image/png", forHTTPHeaderField: "Content-Type")
            let (_, response) = try await session.data(for: request, delegate: IconHostingRedirectPolicy())
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw IconHostingError.uploadFailed((response as? HTTPURLResponse)?.statusCode ?? 0)
            }
            // Bark downloads without credentials. Verify those exact public bytes before sending.
            var download = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            download.timeoutInterval = 5
            let (data, publicResponse) = try await session.data(for: download, delegate: IconHostingRedirectPolicy())
            guard (publicResponse as? HTTPURLResponse)?.statusCode == 200,
                  SHA256.hash(data: data) == SHA256.hash(data: png) else {
                throw IconHostingError.publicDownloadFailed
            }
            return key
        }
        uploads[key] = upload
        defer { uploads[key] = nil }
        let result = try await upload.value
        cache = cache.filter { $0.value.expires > now() }
        if cache.count >= 512 { cache.removeAll() }
        cache[key] = Entry(url: result, expires: now().addingTimeInterval(24 * 3600))
        if let cacheURL {
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(cache) { try? data.write(to: cacheURL, options: .atomic) }
        }
        return result
    }
}

@MainActor enum LocalAppIcon {
    static func png(bundleID: String) -> Data? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                ?? (bundleID == Bundle.main.bundleIdentifier ? Bundle.main.bundleURL : nil),
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 128,
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: 128, height: 128))
        NSWorkspace.shared.icon(forFile: url.path).draw(in: NSRect(x: 0, y: 0, width: 128, height: 128),
            from: .zero, operation: .copy, fraction: 1)
        return bitmap.representation(using: .png, properties: [:])
    }
}

private final class IconHostingRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

// Internal diagnostics only; icon failures never block notification delivery.
enum IconHostingError: Error {
    case invalidEndpoint, missingLocalIcon, publicDownloadFailed
    case uploadFailed(Int)
}
