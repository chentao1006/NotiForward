import Foundation
import SQLite3

enum LocalStoreError: Error, LocalizedError {
    case unavailableContainer
    case sqlite(String)

    var errorDescription: String? {
        switch self {
        case .unavailableContainer: return "The Application Support directory is unavailable."
        case .sqlite(let message): return message
        }
    }
}
private final class SQLiteConnection: @unchecked Sendable {
    var pointer: OpaquePointer?
    deinit { if let pointer { sqlite3_close(pointer) } }
}

actor LocalStore {
    private let connection: SQLiteConnection
    private var db: OpaquePointer? { connection.pointer }

    init() throws {
        guard let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw LocalStoreError.unavailableContainer
        }
        let directory = applicationSupport.appendingPathComponent("NotiForward", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("noti-forward.sqlite")
#if !APP_STORE
        Self.migrateFromUnsandboxedLocation(to: url)
#endif
        try self.init(databaseURL: url)
    }

    /// Test-only callers can use an isolated database. Production always uses `init()`.
    init(databaseURL url: URL) throws {
        let connection = SQLiteConnection()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &connection.pointer, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw LocalStoreError.sqlite("Unable to open local database")
        }
        sqlite3_busy_timeout(connection.pointer, 2_000)
        try Self.exec(connection.pointer, "PRAGMA journal_mode=WAL")
        try Self.exec(connection.pointer, "PRAGMA foreign_keys=ON")
        try Self.exec(connection.pointer, Self.schema)
        self.connection = connection
    }

// Direct builds only: reading outside the container needs a temporary-exception entitlement,
// which the App Store build does not have (and never had an unsandboxed predecessor).
#if !APP_STORE
    /// Builds before sandboxing kept the database in the real ~/Library/Application Support;
    /// the sandbox redirects that to the app container, so copy it over once.
    private static func migrateFromUnsandboxedLocation(to url: URL) {
        let fileManager = FileManager.default
        guard !fileManager.fileExists(atPath: url.path) else { return }
        let legacy = realHomeDirectory.appendingPathComponent("Library/Application Support/NotiForward/noti-forward.sqlite")
        guard legacy.path != url.path, fileManager.fileExists(atPath: legacy.path) else { return }
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: legacy.path + suffix)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            try? fileManager.copyItem(at: source, to: URL(fileURLWithPath: url.path + suffix))
        }
    }
#endif

    func loadSettings() throws -> (GeneralSettings, RuleConfiguration) {
        let general: GeneralSettings = try decodeSetting(key: "general") ?? GeneralSettings()
        let rules: RuleConfiguration = try decodeSetting(key: "rules") ?? .initial
        return (general, rules)
    }

    func loadExternalClients() throws -> ExternalClientsSettings {
        try decodeSetting(key: "external_clients") ?? ExternalClientsSettings()
    }

    func loadClients() throws -> ClientsSettings {
        if let saved: ClientsSettings = try decodeSetting(key: "clients") { return saved }
        let (general, _) = try loadSettings()
        let previous = try loadExternalClients()
        var copied = ClientsSettings.copyingLegacy(general)
        for bark in previous.barkClients where !copied.clients.contains(where: { $0.id == bark.id }) {
            copied.clients.append(.bark(bark))
        }
        for client in previous.clients where !copied.clients.contains(where: { $0.id == client.id }) {
            copied.clients.append(ClientConfiguration(client))
        }
        // Only the new key is written; legacy records remain available for rollback.
        try encodeSetting(key: "clients", value: copied)
        return copied
    }

    func save(clients: ClientsSettings) throws { try encodeSetting(key: "clients", value: clients) }

    func save(general: GeneralSettings) throws { try encodeSetting(key: "general", value: general) }
    func save(rules: RuleConfiguration) throws { try encodeSetting(key: "rules", value: rules) }
    func save(externalClients: ExternalClientsSettings) throws { try encodeSetting(key: "external_clients", value: externalClients) }

    func generalBackups() throws -> [GeneralSettings] {
        try blobs(sql: "SELECT value FROM settings_backups WHERE key='general' ORDER BY created_at DESC, rowid DESC")
            .compactMap { try? JSONDecoder.notiForward.decode(GeneralSettings.self, from: $0) }
    }

    func recordRecentSources(from notifications: [CapturedNotification]) throws {
        for notification in notifications {
            let identifier = notification.sourceBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = identifier.lowercased()
            guard !identifier.isEmpty,
                  normalized != "com.ct106.notiforward",
                  !normalized.hasPrefix("com.ct106.notiforward.") else { continue }
            try statement("""
                INSERT INTO recent_sources(identifier,name,last_seen_at) VALUES(?,?,?)
                ON CONFLICT(identifier) DO UPDATE SET name=excluded.name,last_seen_at=max(recent_sources.last_seen_at,excluded.last_seen_at)
                """) { statement in
                bind(normalized, at: 1, to: statement)
                bind(notification.sourceAppName, at: 2, to: statement)
                sqlite3_bind_double(statement, 3, notification.originalDate.timeIntervalSince1970)
            }
        }
        try statement("DELETE FROM recent_sources WHERE identifier NOT IN (SELECT identifier FROM recent_sources ORDER BY last_seen_at DESC LIMIT 200)") { _ in }
    }

    func recentSources(limit: Int = 50) throws -> [RecentNotificationSource] {
        guard let db else { throw LocalStoreError.sqlite("Database is closed") }
        var raw: OpaquePointer?
        let sql = "SELECT lower(identifier),name,max(last_seen_at) FROM recent_sources GROUP BY lower(identifier) ORDER BY max(last_seen_at) DESC LIMIT ?"
        guard sqlite3_prepare_v2(db, sql, -1, &raw, nil) == SQLITE_OK, let statement = raw else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(limit))
        var result: [RecentNotificationSource] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let identifier = string(statement, 0)
            let name = string(statement, 1)
            result.append(RecentNotificationSource(
                identifier: identifier,
                name: name.isEmpty ? identifier : name,
                lastSeenAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 2))
            ))
        }
        return result
    }

    func enqueue(_ notification: CapturedNotification, deviceIDs: [UUID]) throws {
        let data = try JSONEncoder.notiForward.encode(PendingNotification(notification: notification, remainingDeviceIDs: deviceIDs))
        try statement("INSERT OR IGNORE INTO pending_notifications(id,payload,created_at) VALUES(?,?,?)") { statement in
            bind(notification.id.uuidString, at: 1, to: statement)
            bind(data, at: 2, to: statement)
            sqlite3_bind_double(statement, 3, Date().timeIntervalSince1970)
        }
    }

    func pendingNotifications(limit: Int = 100) throws -> [PendingNotification] {
        try blobs(sql: "SELECT payload FROM pending_notifications ORDER BY created_at LIMIT ?", limit: limit)
            .compactMap { data in
                if let pending = try? JSONDecoder.notiForward.decode(PendingNotification.self, from: data) { return pending }
                guard let legacy = try? JSONDecoder.notiForward.decode(CapturedNotification.self, from: data) else { return nil }
                return PendingNotification(notification: legacy, remainingDeviceIDs: [])
            }
    }

    func updatePending(_ pending: PendingNotification) throws {
        let data = try JSONEncoder.notiForward.encode(pending)
        try statement("UPDATE pending_notifications SET payload=? WHERE id=?") { statement in
            bind(data, at: 1, to: statement)
            bind(pending.notification.id.uuidString, at: 2, to: statement)
        }
    }

    func removePending(id: UUID) throws {
        try statement("DELETE FROM pending_notifications WHERE id=?") { bind(id.uuidString, at: 1, to: $0) }
    }

    func captureSnapshot() throws -> Set<String>? {
        try decodeSetting(key: "notification_snapshot_v1")
    }

    func saveCaptureSnapshot(_ signatures: Set<String>) throws {
        try encodeSetting(key: "notification_snapshot_v1", value: signatures)
    }

    func syncCursor() throws -> Int64 {
        let value: Int64? = try decodeSetting(key: "notification_cursor")
        return value ?? 0
    }

    func saveSyncCursor(_ cursor: Int64) throws { try encodeSetting(key: "notification_cursor", value: cursor) }

    func purgePending(olderThan cutoff: Date) throws {
        try statement("DELETE FROM pending_notifications WHERE created_at < ?") { sqlite3_bind_double($0, 1, cutoff.timeIntervalSince1970) }
    }

    private func encodeSetting<T: Encodable>(key: String, value: T) throws {
        let data = try JSONEncoder.notiForward.encode(value)
        // Preserve the last known-good value before changing it. Settings contain routing
        // credentials and rules, so an interrupted migration must always be reversible.
        try statement("INSERT INTO settings_backups(key,value,created_at) SELECT key,value,? FROM settings WHERE key=? AND value<>?") { statement in
            sqlite3_bind_double(statement, 1, Date().timeIntervalSince1970)
            bind(key, at: 2, to: statement)
            bind(data, at: 3, to: statement)
        }
        try statement("INSERT INTO settings(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value") { statement in
            bind(key, at: 1, to: statement)
            bind(data, at: 2, to: statement)
        }
        // Keep a bounded local history per setting. SQLite's rowid keeps this compatible
        // with databases created by every older app release.
        try statement("DELETE FROM settings_backups WHERE key=? AND rowid NOT IN (SELECT rowid FROM settings_backups WHERE key=? ORDER BY created_at DESC, rowid DESC LIMIT 10)") { statement in
            bind(key, at: 1, to: statement)
            bind(key, at: 2, to: statement)
        }
    }

    private func decodeSetting<T: Decodable>(key: String) throws -> T? {
        guard let data = try blobs(sql: "SELECT value FROM settings WHERE key=?", textValue: key).first else { return nil }
        return try JSONDecoder.notiForward.decode(T.self, from: data)
    }

    private func blobs(sql: String, textValue: String? = nil, limit: Int? = nil) throws -> [Data] {
        guard let db else { throw LocalStoreError.sqlite("Database is closed") }
        var raw: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &raw, nil) == SQLITE_OK, let statement = raw else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        if let textValue { bind(textValue, at: 1, to: statement) }
        if let limit { sqlite3_bind_int(statement, 1, Int32(limit)) }
        var result: [Data] = []
        while sqlite3_step(statement) == SQLITE_ROW, let pointer = sqlite3_column_blob(statement, 0) {
            result.append(Data(bytes: pointer, count: Int(sqlite3_column_bytes(statement, 0))))
        }
        return result
    }

    private func statement(_ sql: String, bindValues: (OpaquePointer) throws -> Void) throws {
        guard let db else { throw LocalStoreError.sqlite("Database is closed") }
        var raw: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &raw, nil) == SQLITE_OK, let statement = raw else { throw lastError() }
        defer { sqlite3_finalize(statement) }
        try bindValues(statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw lastError() }
    }

    private func lastError() -> LocalStoreError {
        .sqlite(db.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error")
    }

    private static func exec(_ db: OpaquePointer?, _ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "Unknown SQLite error"
            sqlite3_free(error)
            throw LocalStoreError.sqlite(message)
        }
    }

    private static let schema = """
    CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value BLOB NOT NULL);
    CREATE TABLE IF NOT EXISTS settings_backups(key TEXT NOT NULL, value BLOB NOT NULL, created_at REAL NOT NULL);
    CREATE TABLE IF NOT EXISTS pending_notifications(id TEXT PRIMARY KEY, payload BLOB NOT NULL, created_at REAL NOT NULL);
    CREATE TABLE IF NOT EXISTS recent_sources(identifier TEXT PRIMARY KEY, name TEXT NOT NULL, last_seen_at REAL NOT NULL);
    """
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private func bind(_ value: String?, at index: Int32, to statement: OpaquePointer) {
    guard let value else { sqlite3_bind_null(statement, index); return }
    sqlite3_bind_text(statement, index, value, -1, sqliteTransient)
}

private func bind(_ value: Data, at index: Int32, to statement: OpaquePointer) {
    _ = value.withUnsafeBytes { bytes in
        sqlite3_bind_blob(statement, index, bytes.baseAddress, Int32(bytes.count), sqliteTransient)
    }
}

private func string(_ statement: OpaquePointer, _ index: Int32) -> String {
    sqlite3_column_text(statement, index).map { String(cString: $0) } ?? ""
}

