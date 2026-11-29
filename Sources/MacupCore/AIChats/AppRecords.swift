import Darwin
import Foundation

/// One Claude.app session record: `claude-code-sessions/<account>/<org>/local_<id>.json`.
struct AppSession {
    /// cliSessionId and lastAssistantCliSessionId, whichever are set.
    let ids: [String]
    let archived: Bool
    let title: String
    let cwd: String?
    let originCwd: String?
    let lastActivity: Date?
}

/// What Claude.app says about its sessions. Unreadable records offer no Claude Code chat at all: never guess.
enum AppRecords {
    case absent
    case unreadable
    /// Claude.app is there with no session record: nothing protects the sessions it may show.
    case empty
    case loaded([AppSession])

    static let recentDays = 7.0

    static func folder(_ home: String) -> String { home + "/Library/Application Support/Claude/claude-code-sessions" }

    static func load(_ run: Run, transcriptIDs: Set<String>, live: [LiveSession], now: Date) -> AppRecords {
        load(home: run.env.home, apps: run.env.apps.split(separator: ":").map(String.init), transcriptIDs: transcriptIDs,
             hosts: Set(live.compactMap(\.host)), now: now)
    }

    /// `hosts`: the records Claude.app's running Claude Code sessions name, each of which must be there.
    static func load(home: String, apps: [String], transcriptIDs: Set<String>, hosts: Set<String>, now: Date) -> AppRecords {
        let library = home + "/Library", support = library + "/Application Support", claude = support + "/Claude", root = folder(home)
        // only a Claude folder that is not there, with no Claude.app installed, means no Claude.app: one on a disk that is not
        // mounted, or records an update moved, must offer nothing
        if !Checks.exists(claude) {
            let missing = errno == ENOENT
            return missing && !Run.isSymlink(library) && !Run.isSymlink(support) && hosts.isEmpty
                && !apps.contains(where: { Checks.exists($0 + "/Claude.app") }) ? .absent : .unreadable
        }
        if !Checks.exists(root) { return Run.isDirectory(claude) && !Run.isSymlink(claude) ? .empty : .unreadable }
        var sessions: [AppSession] = [], knownFormat = false, recordNames = Set<String>()
        guard let accounts = Cleaners.sortedNames(root) else { return .unreadable }
        for account in accounts where Run.isDirectory(root + "/" + account) {
            guard let orgs = Cleaners.sortedNames(root + "/" + account) else { return .unreadable }
            for org in orgs where Run.isDirectory(root + "/" + account + "/" + org) {
                let records = root + "/" + account + "/" + org
                guard let names = Cleaners.sortedNames(records) else { return .unreadable }
                for name in names where name.hasPrefix("local_") && name.hasSuffix(".json") {
                    recordNames.insert(String(name.dropLast(5)))
                    // JSONSerialization, not JSONValue: the records run to hundreds of MB, and check.sizes reads them on every run
                    guard let data = FileManager.default.contents(atPath: records + "/" + name),
                          let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return .unreadable }
                    guard let fields = json as? [String: Any] else { return .unreadable }
                    if fields["cliSessionId"] is String, isBool(fields["isArchived"]) { knownFormat = true }
                    sessions.append(session(fields))
                }
            }
        }
        if sessions.isEmpty { return .empty }
        // renamed keys, a renamed file or a new folder level would still parse, match no transcript, and offer sessions the app
        // still shows; a session it shows without an id or an activity time may be one in a newer format
        if !knownFormat || sessions.contains(where: { !$0.archived && ($0.ids.isEmpty || $0.lastActivity == nil) }) { return .unreadable }
        // a session Claude.app runs now without its record here: the records are kept elsewhere
        if !hosts.isSubset(of: recordNames) { return .unreadable }
        let recent = sessions.filter { !$0.archived && !$0.ids.isEmpty && ($0.lastActivity ?? .distantPast) >= now.addingTimeInterval(-recentDays * 86400) }
        let found = recent.filter { $0.ids.contains(where: transcriptIDs.contains) }.count
        return found * 2 < recent.count ? .unreadable : .loaded(sessions)
    }

    static func session(_ fields: [String: Any]) -> AppSession {
        let ids = [fields["cliSessionId"], fields["lastAssistantCliSessionId"]].compactMap { $0 as? String }.filter { !$0.isEmpty }
        return AppSession(ids: ids, archived: isBool(fields["isArchived"]) && (fields["isArchived"] as? Bool ?? false), title: fields["title"] as? String ?? "",
                          cwd: fields["cwd"] as? String, originCwd: fields["originCwd"] as? String, lastActivity: date(fields["lastActivityAt"]))
    }

    static func isBool(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    /// Epoch milliseconds or ISO 8601.
    static func date(_ value: Any?) -> Date? {
        if let number = value as? NSNumber, !isBool(number) { return Date(timeIntervalSince1970: number.doubleValue / 1000) }
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: text)
    }

    /// Unreadable or empty records offer nothing.
    var readable: Bool {
        switch self {
        case .unreadable, .empty: false
        case .absent, .loaded: true
        }
    }

    var sessions: [AppSession] {
        if case .loaded(let sessions) = self { return sessions }
        return []
    }

    func visibleIDs() -> Set<String> { Set(sessions.filter { !$0.archived }.flatMap(\.ids)) }

    func archivedIDs() -> Set<String> { Set(sessions.filter(\.archived).flatMap(\.ids)) }

    func cwds() -> [String] { sessions.flatMap { [$0.cwd, $0.originCwd].compactMap { $0 } } }
}
