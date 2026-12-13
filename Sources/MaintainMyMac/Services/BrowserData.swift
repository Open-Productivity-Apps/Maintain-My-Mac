import Foundation
import SQLite3

/// The Privacy page's cleaning rules, kept in UserDefaults (the page edits the same keys).
struct PrivacyRules: Sendable, Equatable, Hashable {
    /// On: remove only cookies that haven't been used for `cookieDays`. Off: remove them all.
    var smartCookies = true
    var cookieDays = 30
    /// Sites whose cookies always stay, e.g. "github.com" (covers its subdomains too).
    var keepDomains: [String] = []
    /// On: remove only history older than `historyDays`. Off: remove all of it.
    var historyOlderOnly = true
    var historyDays = 30

    static let dayChoices = [7, 30, 90]

    enum Key {
        static let smartCookies = "privacy.smartCookies"
        static let cookieDays = "privacy.cookieDays"
        static let keepDomains = "privacy.keepDomains"
        static let historyOlderOnly = "privacy.historyOlderOnly"
        static let historyDays = "privacy.historyDays"
    }

    static var current: PrivacyRules {
        let d = UserDefaults.standard
        var r = PrivacyRules()
        if let v = d.object(forKey: Key.smartCookies) as? Bool { r.smartCookies = v }
        if let v = d.object(forKey: Key.cookieDays) as? Int, v > 0 { r.cookieDays = v }
        if let v = d.string(forKey: Key.keepDomains) { r.keepDomains = Self.domains(from: v) }
        if let v = d.object(forKey: Key.historyOlderOnly) as? Bool { r.historyOlderOnly = v }
        if let v = d.object(forKey: Key.historyDays) as? Int, v > 0 { r.historyDays = v }
        return r
    }

    /// "github.com, https://www.apple.com/uk" → ["github.com", "apple.com"]
    static func domains(from text: String) -> [String] {
        text.split(whereSeparator: { ",; \n\t".contains($0) }).compactMap { raw in
            var s = raw.lowercased()
            if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
            s = String(s.split(separator: "/").first ?? "")
            if s.hasPrefix("www.") { s.removeFirst(4) }
            s = s.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            return s.contains(".") ? s : nil
        }
    }

    func keeps(host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return keepDomains.contains { h == $0 || h.hasSuffix("." + $0) }
    }
}

/// Row-level cleaning of browser databases: old cookies and old history, leaving recent ones.
/// Each database gets a copy in the Trash before it's changed, so nothing is lost for good.
enum BrowserData {
    enum Kind: String, Sendable, Hashable {
        case chromiumCookies, chromiumHistory, firefoxCookies
    }

    struct Job: Sendable, Equatable, Hashable {
        let kind: Kind
        let databases: [URL]
        let rules: PrivacyRules
        let browser: String
    }

    struct Preview: Sendable { var remove = 0; var keep = 0; var sites = 0; var bytes: Int64 = 0 }

    // MARK: Time

    /// Chromium counts microseconds since 1601-01-01; Firefox since 1970.
    private static func cutoff(_ kind: Kind, days: Int) -> Int64 {
        let since1970 = Date().addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970
        switch kind {
        case .chromiumCookies, .chromiumHistory: return Int64((since1970 + 11_644_473_600) * 1_000_000)
        case .firefoxCookies: return Int64(since1970 * 1_000_000)
        }
    }

    // MARK: Preview (for the scan; the browser may be running)

    /// What a job would remove and keep. Opens each database read-only and without locking
    /// (`immutable=1`), so it works while the browser has it open.
    static func preview(_ job: Job) -> Preview {
        var p = Preview()
        var removedHosts = Set<String>()
        for db in job.databases {
            guard let handle = open(db, readOnly: true) else { continue }
            defer { sqlite3_close(handle) }
            let rows = targetRows(handle, job)
            p.remove += rows.remove.count
            p.keep += rows.keep
            removedHosts.formUnion(rows.hosts)
            let total = rows.remove.count + rows.keep
            if total > 0 {
                p.bytes += Int64(Double(FileOps.size(db)) * Double(rows.remove.count) / Double(total))
            }
        }
        p.sites = removedHosts.count
        return p
    }

    // MARK: Clean (the browser is closed; CleanGroup's blocking check makes sure)

    /// Removes the rows, then compacts the file. Returns the bytes freed, or nil if a database
    /// couldn't be changed.
    static func clean(_ job: Job) -> Int64? {
        var freed: Int64 = 0
        for db in job.databases {
            let before = sizeWithSidecars(db)
            backUp(db, browser: job.browser, kind: job.kind)
            guard let handle = open(db, readOnly: false) else { return nil }
            defer { sqlite3_close(handle) }
            let rows = targetRows(handle, job)
            guard !rows.remove.isEmpty else { continue }
            guard exec(handle, "BEGIN IMMEDIATE") else { return nil }
            var ok = true
            for chunk in stride(from: 0, to: rows.remove.count, by: 500) {
                let ids = rows.remove[chunk..<min(chunk + 500, rows.remove.count)].map(String.init).joined(separator: ",")
                for sql in deleteSQL(job.kind, ids: ids) where !exec(handle, sql) { ok = false }
            }
            if ok, job.kind == .chromiumHistory {
                // Pages no longer visited at all, and searches that pointed at them.
                ok = exec(handle, "DELETE FROM urls WHERE id NOT IN (SELECT DISTINCT url FROM visits)")
                    && exec(handle, "DELETE FROM keyword_search_terms WHERE url_id NOT IN (SELECT id FROM urls)")
            }
            guard ok, exec(handle, "COMMIT") else { _ = exec(handle, "ROLLBACK"); return nil }
            _ = exec(handle, "VACUUM")
            freed += max(0, before - sizeWithSidecars(db))
        }
        return freed
    }

    // MARK: Queries

    private struct Rows { var remove: [Int64] = []; var keep = 0; var hosts = Set<String>() }

    /// Row ids to remove: cookies not used since the cutoff (unless their site is kept), or
    /// visits older than the cutoff. With the rule switched off, everything.
    private static func targetRows(_ db: OpaquePointer, _ job: Job) -> Rows {
        var rows = Rows()
        let r = job.rules
        let sql: String
        let days: Int
        let all: Bool
        switch job.kind {
        case .chromiumCookies:
            sql = "SELECT rowid, host_key, last_access_utc FROM cookies"; days = r.cookieDays; all = !r.smartCookies
        case .firefoxCookies:
            sql = "SELECT id, host, lastAccessed FROM moz_cookies"; days = r.cookieDays; all = !r.smartCookies
        case .chromiumHistory:
            sql = "SELECT visits.id, urls.url, visits.visit_time FROM visits LEFT JOIN urls ON urls.id = visits.url"
            days = r.historyDays; all = !r.historyOlderOnly
        }
        let cut = cutoff(job.kind, days: days)
        let isCookies = job.kind != .chromiumHistory
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return rows }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            let text = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            let time = sqlite3_column_int64(stmt, 2)
            let host = isCookies ? text : (URL(string: text)?.host ?? "")
            let old = all || time < cut
            if old && !(isCookies && r.keeps(host: host)) {
                rows.remove.append(id)
                if !host.isEmpty { rows.hosts.insert(host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
            } else {
                rows.keep += 1
            }
        }
        return rows
    }

    private static func deleteSQL(_ kind: Kind, ids: String) -> [String] {
        switch kind {
        case .chromiumCookies: return ["DELETE FROM cookies WHERE rowid IN (\(ids))"]
        case .firefoxCookies: return ["DELETE FROM moz_cookies WHERE id IN (\(ids))"]
        case .chromiumHistory: return ["DELETE FROM visits WHERE id IN (\(ids))"]
        }
    }

    // MARK: SQLite

    private static func open(_ url: URL, readOnly: Bool) -> OpaquePointer? {
        var db: OpaquePointer?
        let path = readOnly
            ? "file:\(url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path)?immutable=1"
            : url.path
        let flags = readOnly ? (SQLITE_OPEN_READONLY | SQLITE_OPEN_URI) : SQLITE_OPEN_READWRITE
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(db, 3000)
        return db
    }

    @discardableResult
    private static func exec(_ db: OpaquePointer, _ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private static func sizeWithSidecars(_ db: URL) -> Int64 {
        ["", "-journal", "-wal", "-shm"].reduce(0) { $0 + FileOps.size(URL(fileURLWithPath: db.path + $1)) }
    }

    /// A copy of the database (and its journal) in the Trash, named for what it was.
    private static func backUp(_ db: URL, browser: String, kind: Kind) {
        let fm = FileManager.default
        let what = kind == .chromiumHistory ? "History" : "Cookies"
        let stamp = Date().formatted(.iso8601.year().month().day())
        // The profile folder ("Default", "Profile 1"…), so two profiles don't share a name.
        var parent = db.deletingLastPathComponent()
        if parent.lastPathComponent == "Network" { parent = parent.deletingLastPathComponent() }
        let folder = fm.temporaryDirectory.appendingPathComponent(
            "\(browser) \(what) (\(parent.lastPathComponent)) before cleanup \(stamp)")
        try? fm.removeItem(at: folder)
        guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return }
        for suffix in ["", "-journal", "-wal", "-shm"] {
            let src = URL(fileURLWithPath: db.path + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            try? fm.copyItem(at: src, to: folder.appendingPathComponent(src.lastPathComponent))
        }
        try? fm.trashItem(at: folder, resultingItemURL: nil)
    }
}
