import CryptoKit
import Darwin
import Foundation

/// A Sparkle feed: the versions an app's developer offers, as the app itself reads them.
struct Appcast {
    struct Item {
        /// sparkle:version, compared with CFBundleVersion.
        var version = ""
        /// sparkle:shortVersionString, for people.
        var short = ""
        var channel = ""
        var minimumSystem = ""
        var maximumSystem = ""
        var hardware = ""
        /// Empty or "macos"; one feed can serve Windows too.
        var system = ""

        var displayVersion: String { short.split(separator: " ").first.map(String.init) ?? version }

        func supports(system macOS: String, arm: Bool) -> Bool {
            ["", "macos"].contains(system) && !Updates.isNewer(minimumSystem, than: macOS)
                && (maximumSystem.isEmpty || !Updates.isNewer(macOS, than: maximumSystem))
                && (arm || !hardware.contains("arm64"))
        }
    }

    var items: [Item]

    /// nil when it is no feed, or a broken one.
    static func parse(_ data: Data) -> Appcast? {
        let reader = AppcastReader(), parser = XMLParser(data: data)
        parser.delegate = reader
        return parser.parse() && !reader.items.isEmpty ? Appcast(items: reader.items) : nil
    }

    func answer(_ app: InstalledApp, system: String, arm: Bool) -> AppAnswer {
        guard !app.build.isEmpty else { return .unknown(.noVersion) }
        // who has a beta gets the next one; everyone else only what is on no channel
        let channel = items.first { !Self.isNewer($0.version, than: app.build) && !Self.isNewer(app.build, than: $0.version) }?.channel ?? ""
        let offered = items.filter { item in
            !item.version.isEmpty && ["", channel].contains(item.channel) && item.supports(system: system, arm: arm)
        }
        guard let newest = offered.max(by: { Self.isNewer($1.version, than: $0.version) }) else { return .unknown(.noFeedVersion) }
        if Self.isNewer(app.build, than: newest.version) { return .unknown(.olderFeed) }
        guard Self.isNewer(newest.version, than: app.build) else { return .current(via: .sparkle) }
        let short = newest.displayVersion
        return .outdated(to: short == app.number ? "\(short) (\(newest.version))" : short, via: .sparkle)
    }

    func excludes(_ version: String, system: String, arm: Bool) -> Bool {
        let key = Updates.versionKey(version)
        let matches = items.filter { Updates.versionKey($0.displayVersion) == key }
        return !matches.isEmpty && !matches.contains { $0.supports(system: system, arm: arm) }
    }

    /// As Sparkle's SUStandardVersionComparator: nothing after a dash counts, and 1.0b2 comes before 1.0.
    static func isNewer(_ version: String, than other: String) -> Bool {
        func parts(_ text: String) -> (String, String) {
            let counted = text.prefix { $0 != "-" }, number = counted.prefix { !$0.isLetter }
            return (String(number), String(counted.dropFirst(number.count)))
        }
        return Updates.isNewer(parts(version), than: parts(other))
    }
}

extension Updates {
    /// Versions as their numbers and what makes them a beta: of the same numbers, the one without a beta part is the newest.
    static func isNewer(_ new: (number: String, beta: String), than old: (number: String, beta: String)) -> Bool {
        if isNewer(new.number, than: old.number) { return true }
        if isNewer(old.number, than: new.number) { return false }
        if new.beta.isEmpty || old.beta.isEmpty { return new.beta.isEmpty && !old.beta.isEmpty }
        return new.beta.compare(old.beta, options: .numeric) == .orderedDescending
    }

    static let feedCacheSeconds = 3 * 60 * 60.0
    /// So many servers that do not answer mean a network that lets nothing through: each one costs up to 20 seconds.
    static let feedTimeoutsAllowed = 3

    /// What an app's feed says, from the cache while it is fresh; nil when it cannot be fetched or `parse` cannot read it. Only
    /// what can be read is cached.
    static func feed<Feed>(_ run: Run, _ url: String, _ parse: (Data) -> Feed?) -> Feed? {
        func read(_ path: String) -> Feed? { FileManager.default.contents(atPath: path).flatMap(parse) }
        let folder = run.env.cacheDir + "/feeds"
        let name = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
        let cached = "\(folder)/\(name)", fresh = cached + ".new"
        if let changed = (try? FileManager.default.attributesOfItem(atPath: cached))?[.modificationDate] as? Date,
           (0..<feedCacheSeconds).contains(Date().timeIntervalSince(changed)), let feed = read(cached) { return feed }
        guard run.appScan.feedTimeouts < feedTimeoutsAllowed else { return nil }
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        unlink(fresh)
        defer { unlink(fresh) }
        // the url comes from the app: -g takes its brackets as they are, =https refuses a redirect to http
        let curl = ["curl", "-fsSLg", "--compressed", "--proto", "=https", "--connect-timeout", "10", "--max-time", "20", "--max-filesize", "20000000", "-o", fresh, url]
        let status = run.shell.tl(30, curl, stderr: .null)
        if [28, 124].contains(status) { run.appScan.feedTimeouts += 1 }   // curl's own time limit, or tl's
        guard status == 0, let feed = read(fresh) else { return nil }
        rename(fresh, cached)
        return feed
    }
}

private final class AppcastReader: NSObject, XMLParserDelegate {
    var items: [Appcast.Item] = []
    private var item: Appcast.Item?
    private var text = ""
    private var inDeltas = false

    func parser(_: XMLParser, didStartElement element: String, namespaceURI _: String?, qualifiedName _: String?, attributes: [String: String]) {
        text = ""
        switch element {
        case "item": item = Appcast.Item()
        case "sparkle:deltas": inDeltas = true   // its enclosures are patches from older versions
        case "enclosure" where !inDeltas:
            // older feeds say the version here; an element of its own wins, whichever comes first
            if item?.version.isEmpty == true { item?.version = attributes["sparkle:version"] ?? "" }
            if item?.short.isEmpty == true { item?.short = attributes["sparkle:shortVersionString"] ?? "" }
            item?.system = attributes["sparkle:os"] ?? ""
        default: break
        }
    }

    func parser(_: XMLParser, foundCharacters characters: String) { text += characters }

    func parser(_: XMLParser, didEndElement element: String, namespaceURI _: String?, qualifiedName _: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch element {
        case "item":
            if let item { items.append(item) }
            item = nil
        case "sparkle:deltas": inDeltas = false
        case "sparkle:version": item?.version = value
        case "sparkle:shortVersionString": item?.short = value
        case "sparkle:channel": item?.channel = value
        case "sparkle:minimumSystemVersion": item?.minimumSystem = value
        case "sparkle:maximumSystemVersion": item?.maximumSystem = value
        case "sparkle:hardwareRequirements": item?.hardware = value
        default: break
        }
    }
}
