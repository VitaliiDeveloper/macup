import Darwin
import Foundation

/// Homebrew's cask catalog: which version each cask has of the app it installs.
struct CaskCatalog {
    struct Cask {
        let token: String
        let version: String
        /// The bundle ids it quits before an uninstall: mostly the app's own, sometimes another's.
        let quits: [String]
        /// `brew install --cask --adopt` can take over an app of this name.
        var adopts = false
    }

    /// "Name.app" → the casks that install an app of that name.
    private(set) var casks: [String: [Cask]] = [:]
    /// The same by the cask's own name ("Tailscale"): a pkg does not say which app it installs.
    private(set) var titles: [String: [Cask]] = [:]
    /// The same by the one app file a pkg's cask deletes, when neither of these finds it ("zoom.us.app" of the cask "Zoom").
    private var deleted: [String: [Cask]] = [:]
    /// The names, as installed, of the apps brew itself installed here.
    private(set) var brewed: Set<String> = []
    /// "Name.app" by the name of an installed cask that does not say which app it installs → the bundle ids it quits.
    private var installerIDs: [String: Set<String>] = [:]

    func installed(_ file: String, id: String) -> Bool {
        brewed.contains(file) || (!id.isEmpty && installerIDs[file]?.contains(id) == true)
    }

    /// The catalog on this Mac, refreshed when Homebrew has a newer one; a failed download keeps the last copy.
    static func download(_ run: Run) -> CaskCatalog? {
        let catalog = path(run), fresh = catalog + ".new"
        try? FileManager.default.createDirectory(atPath: run.env.cacheDir, withIntermediateDirectories: true)
        // -z: downloads the catalog (about 20 MB) only when it changed
        let ifNewer = Files.hasContent(catalog) ? ["-z", catalog] : []
        let curl = ["curl", "-fsSL", "--compressed", "--max-time", "60"] + ifNewer + ["-o", fresh, "https://formulae.brew.sh/api/cask.json"]
        if run.shell.tl(0, curl, stderr: .null) == 0, Files.hasContent(fresh) { rename(fresh, catalog) }
        unlink(fresh)
        return Files.hasContent(catalog) ? read(run, catalog) : nil
    }

    static func path(_ run: Run) -> String { run.env.cacheDir + "/cask.json" }

    /// nil when the file is no catalog, or brew does not answer.
    static func read(_ run: Run, _ path: String) -> CaskCatalog? {
        // a brew that does not answer leaves its casks unknown: they would all look like apps outside Homebrew
        guard let listed = run.shell.capture(["brew", "list", "--cask"], seconds: run.probeSeconds) else { return nil }
        let installed = Set(listed.output.split(whereSeparator: \.isWhitespace).map(String.init))
        var entries: [JSONValue] = [], catalog = CaskCatalog()
        switch JSONValue.parse(file: path) {
        case .array(let items)?: entries = items
        case .string("")?: break   // Python iterates nothing in these
        case .object(let fields)? where fields.isEmpty: break
        default: return nil
        }
        for cask in entries {
            guard case .object = cask, let token = cask["token"]?.string else { return nil }
            var artifacts: [JSONValue] = []
            switch cask["artifacts"] {
            case .array(let items)?: artifacts = items
            case nil, .string("")?: break   // Python iterates nothing in these
            case .object(let fields)? where fields.isEmpty: break
            default: return nil
            }
            let version = String((cask["version"] ?? .string("")).pythonString.split(separator: ",", omittingEmptySubsequences: false).first ?? "")
            let uninstall = artifacts.flatMap { items($0["uninstall"]) }
            let found = Cask(token: token, version: version, quits: uninstall.flatMap { strings($0["quit"]) })
            // "@": a beta or another channel of the same app
            let isChannel = token.contains("@")
            if !artifacts.contains(where: { $0["app"]?.isTruthy == true }),
               artifacts.contains(where: { $0["pkg"]?.isTruthy == true || $0["installer"]?.isTruthy == true }) {
                let paths = uninstall.flatMap { strings($0["delete"]) }.filter { $0.hasSuffix(".app") && ($0.hasPrefix("/Applications/") || $0.hasPrefix("$APPDIR/")) }
                if installed.contains(token) {
                    // what brew deletes with the cask is the cask's, also when it names no bundle id (Zoom) or another's (Microsoft Teams)
                    for path in paths { catalog.brewed.insert((path as NSString).lastPathComponent) }
                    for title in strings(cask["name"]) { catalog.installerIDs[title + ".app", default: []].formUnion(found.quits) }
                }
                // of several apps, or in a folder of its own: often a helper or an uninstaller
                if !isChannel, paths.count == 1, let path = paths.first as NSString?, ["/Applications", "$APPDIR"].contains(path.deletingLastPathComponent) {
                    catalog.deleted[path.lastPathComponent, default: []].append(found)
                }
            }
            if !isChannel, !found.quits.isEmpty { for title in strings(cask["name"]) { catalog.titles[title, default: []].append(found) } }
            for artifact in artifacts {
                guard case .object = artifact else { return nil }
                guard let app = artifact["app"], app.isTruthy else { continue }
                if case .string = app { continue }
                guard case .array(let names) = app else { return nil }
                guard let source = names.first?.string else { continue }
                let name = (source as NSString).lastPathComponent
                // ["Telegram.app", {"target": "Telegram Desktop.app"}]: brew renames it, a download from the site does not
                if installed.contains(token) { catalog.brewed.insert((names.last?["target"]?.string as NSString?)?.lastPathComponent ?? name) }
                if !isChannel {
                    var listed = found
                    listed.adopts = cask["disabled"]?.isTruthy != true && names.last?["target"] == nil
                    catalog.casks[name, default: []].append(listed)
                }
            }
        }
        return catalog
    }

    private static func items(_ value: JSONValue?) -> [JSONValue] {
        if case .array(let items)? = value { return items }
        return []
    }

    /// One string, or a list of them.
    private static func strings(_ value: JSONValue?) -> [String] {
        value?.string.map { [$0] } ?? items(value).compactMap(\.string)
    }

    func answer(_ app: InstalledApp) -> AppAnswer {
        let have = app.number
        guard !have.isEmpty else { return .unknown(.noVersion) }
        var found = casks[app.name + ".app"] ?? []
        let named = !found.isEmpty
        // casks with one app name and different versions are different apps (Telegram): the bundle id tells which is this one
        if Set(found.map(\.version)).count != 1 { found = (named ? found : titles[app.name] ?? []).filter { $0.quits.contains(app.id) } }
        let byFile = found.isEmpty && !named
        if byFile { found = deleted[app.name + ".app"] ?? [] }
        guard let new = found.first?.version, Set(found.map(\.version)).count == 1 else { return .unknown(named || !found.isEmpty ? .severalCasks : .notInCatalog) }
        let newest = Updates.versionKey(new)
        guard !newest.isEmpty else { return .unknown(.noCatalogVersion) }   // "latest"
        // the cask may number the whole package: Anaconda 2026.07 says nothing about its Anaconda-Navigator 2.7
        if byFile, newest.first != Updates.versionKey(have).first { return .unknown(.noCatalogVersion) }
        if newest == Updates.versionKey(app.build) { return .current(via: .cask) }   // 7.2.5.90525 is Zoom's "7.2.5 (90525)"
        if Updates.isNewer(new, than: have) { return .outdated(to: new, via: .cask) }
        return Updates.isNewer(have, than: new) ? .unknown(.olderSource) : .current(via: .cask)
    }

    /// The cask that can take over this app. Homebrew looks for it by the cask's name in `folder` only: anywhere else it would
    /// install a second copy.
    func adopting(_ app: InstalledApp, in folder: String) -> String? {
        guard app.path == "\(folder)/\(app.name).app", var found = casks[app.name + ".app"] else { return nil }
        if found.count > 1 { found = found.filter { $0.quits.contains(app.id) } }
        return found.count == 1 && found[0].adopts ? found[0].token : nil
    }
}
