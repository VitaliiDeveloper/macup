import Darwin
import Foundation

/// Homebrew's cask catalog: which version each cask has of the app it installs.
struct CaskCatalog {
    /// "Name.app" → the version in each cask that installs an app of that name.
    private(set) var versions: [String: [String]] = [:]
    /// The names, as installed, of the apps brew itself installed here.
    private(set) var brewed: Set<String> = []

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
        var casks: [JSONValue] = [], catalog = CaskCatalog()
        switch JSONValue.parse(file: path) {
        case .array(let items)?: casks = items
        case .string("")?: break   // Python iterates nothing in these
        case .object(let entries)? where entries.isEmpty: break
        default: return nil
        }
        for cask in casks {
            guard case .object = cask, let token = cask["token"]?.string else { return nil }
            var artifacts: [JSONValue] = []
            switch cask["artifacts"] {
            case .array(let items)?: artifacts = items
            case nil, .string("")?: break   // Python iterates nothing in these
            case .object(let entries)? where entries.isEmpty: break
            default: return nil
            }
            let version = String((cask["version"] ?? .string("")).pythonString.split(separator: ",", omittingEmptySubsequences: false).first ?? "")
            for artifact in artifacts {
                guard case .object = artifact else { return nil }
                guard let app = artifact["app"], app.isTruthy else { continue }
                if case .string = app { continue }
                guard case .array(let names) = app else { return nil }
                guard let source = names.first?.string else { continue }
                let name = (source as NSString).lastPathComponent
                // ["Telegram.app", {"target": "Telegram Desktop.app"}]: brew renames it, a download from the site does not
                if installed.contains(token) { catalog.brewed.insert((names.last?["target"]?.string as NSString?)?.lastPathComponent ?? name) }
                // "@": a beta or another channel of the same app
                if !token.contains("@") { catalog.versions[name, default: []].append(version) }
            }
        }
        return catalog
    }

    func answer(_ app: InstalledApp) -> AppAnswer {
        let have = app.number
        guard !have.isEmpty else { return .unknown(.noVersion) }
        guard let found = versions[app.name + ".app"] else { return .unknown(.notInCatalog) }
        // two casks with one app name and different versions are different apps (Telegram)
        guard let new = found.first, Set(found).count == 1 else { return .unknown(.severalCasks) }
        guard !Updates.versionKey(new).isEmpty else { return .unknown(.noCatalogVersion) }   // "latest"
        if Updates.isNewer(new, than: have) { return .outdated(to: new, via: .cask) }
        return Updates.isNewer(have, than: new) ? .unknown(.olderSource) : .current(via: .cask)
    }
}
