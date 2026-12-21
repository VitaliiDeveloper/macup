import Darwin
import Foundation

/// What is known about the newest version of an app that updates itself.
public enum AppAnswer: Equatable {
    /// Where the newest version was read.
    public enum Source: String {
        case sparkle, electron, github, cask

        var text: String {
            switch self {
            case .sparkle, .electron: "its own update feed"
            case .github: "GitHub releases"
            case .cask: "Homebrew catalog"
            }
        }
    }

    /// Why there is no answer: `rawValue` for --json, `text` for people.
    public enum Reason: String {
        case noVersion = "no_version", notInCatalog = "not_in_catalog", severalCasks = "several_casks", noCatalogVersion = "no_catalog_version", otherNumbering = "other_numbering", olderSource = "older_source"
        case noCatalog = "no_catalog", feedNotHTTPS = "feed_not_https", noFeed = "feed_unavailable", noFeedVersion = "no_feed_version", olderFeed = "older_feed", otherFeed = "feed_unsupported"

        var text: String {
            switch self {
            case .noVersion: "the app does not say its version"
            case .notInCatalog: "not in the Homebrew catalog"
            case .severalCasks: "the Homebrew catalog has several apps with this name"
            case .noCatalogVersion: "the Homebrew catalog says latest instead of a version number"
            case .otherNumbering: "its version in the Homebrew catalog begins with another number: another major version, or another numbering"
            case .olderSource: "the Homebrew catalog is behind the installed version"
            case .noCatalog: "the Homebrew catalog could not be read"
            case .feedNotHTTPS: "its update feed is not https"
            case .noFeed: "its update feed could not be read"
            case .noFeedVersion: "its update feed has no version for this Mac"
            case .olderFeed: "its update feed is behind the installed version"
            case .otherFeed: "macup can't read its kind of update source"
            }
        }
    }

    case outdated(to: String, via: Source)
    case current(via: Source)
    case unknown(Reason)
}

/// Apps that came neither from the App Store nor from Homebrew: they update themselves, macup only says which are behind.
extension Updates {
    static func apps(_ run: Run) {
        let out = run.out, label = "Apps outside Homebrew and the App Store"
        out.step(label)
        let catalog = CaskCatalog.download(run), found = installedApps(run, catalog: catalog)
        run.apps = found.apps.map { ($0, $0.origin == .own ? answer(run, $0, catalog) : nil) }
        for folder in found.unreadable { out.info("Part of %s can't be read: some apps may be missing here", run.env.paths.tildify(folder)) }

        var behind: [(update: UpdateItem, line: String)] = [], current: [String] = [], unknown: [String] = [], canAdopt = false
        let folder = run.env.apps.split(separator: ":").first.map(String.init) ?? ""
        for (app, answer) in run.apps {
            switch answer {
            case .outdated(let new, let via)?:
                var line = "\(app.name) \(app.number) → \(new) (\(out.i18n.translate(via.text)))"
                if run.arguments.apps, let token = catalog?.adopting(app, in: folder) {
                    line += " · brew install --cask --adopt \(token)"
                    canAdopt = true
                }
                behind.append((UpdateItem(source: "app", name: app.name, from: app.number, to: new, path: app.path, via: via.rawValue), line))
            case .current?: current.append("\(app.name) \(app.number)")
            case .unknown(let reason)?:
                unknown.append("\(app.name) — \(out.i18n.translate(reason.text))")
                run.notCompared.append(app.name)
            case nil: break
            }
        }
        if catalog == nil && behind.isEmpty && current.isEmpty {
            run.source("app", Files.hasContent(CaskCatalog.path(run)) ? "unavailable" : "offline")
            out.warn("%s: could not check for updates", out.i18n.translate(label))
        } else {
            run.source("app", "ok")
            if catalog == nil { out.info("Homebrew's catalog could not be read: only apps with their own update feed are checked") }
        }
        for (update, _) in behind { run.found(update) }
        if !behind.isEmpty {
            // the names go into the warning itself: the summary shows warnings without their detail lines
            out.warn("Apps with a newer version: %s (%s) — open or restart them to update", String(behind.count), behind.map(\.update.name).joined(separator: ", "))
            run.lines(behind.map(\.line).joined(separator: "\n"))
            // Homebrew refuses to adopt an app of another version, or adopts it without updating it
            if canAdopt { out.info("To let Homebrew update an app from now on, update it first, then run the command next to it") }
        }
        if !current.isEmpty {
            out.ok("Apps up to date: %s", String(current.count))
            for app in current { out.mdonly(app) }
        }
        if !unknown.isEmpty {
            out.info("Apps macup cannot compare: %s", String(unknown.count))
            for app in unknown { if run.arguments.apps { out.sub(app) } else { out.mdonly(app) } }
        }
        guard run.arguments.apps else { return }
        let plain = run.apps.filter { $0.answer != nil && [$0.app.feed, $0.app.electron?.url ?? ""].contains { !$0.isEmpty && !InstalledApp.isSecure($0) } }.map(\.app.name)
        if !plain.isEmpty { out.info("Update feeds skipped, not https: %s", plain.joined(separator: ", ")) }
        func count(_ origin: InstalledApp.Origin) -> String { String(run.apps.filter { $0.app.origin == origin }.count) }
        out.info("App Store apps: %s, Homebrew: %s, Apple: %s — macup check looks at these", count(.appStore), count(.homebrew), count(.apple))
    }

    /// The app's own feed knows best; the catalog answers when no feed can. Without any answer, the first source says why.
    private static func answer(_ run: Run, _ app: InstalledApp, _ catalog: CaskCatalog?) -> AppAnswer {
        var sources: [() -> AppAnswer] = []
        var appcast: Appcast?
        if !app.feed.isEmpty {
            sources.append {
                guard InstalledApp.isSecure(app.feed) else { return .unknown(.feedNotHTTPS) }
                appcast = feed(run, app.feed, Appcast.parse)
                return appcast?.answer(app, system: systemVersion, arm: isAppleSilicon) ?? .unknown(.noFeed)
            }
        }
        if let electron = app.electron {
            sources.append {
                guard !electron.url.isEmpty else { return .unknown(.otherFeed) }
                guard InstalledApp.isSecure(electron.url) else { return .unknown(.feedNotHTTPS) }
                return feed(run, electron.url, ElectronFeed.version).map { electron.answer(app, newest: $0) } ?? .unknown(.noFeed)
            }
        }
        sources.append { catalog?.answer(app) ?? .unknown(.noCatalog) }
        var reasons: [AppAnswer.Reason] = []
        for source in sources {
            let answer = source()
            switch answer {
            // it comes from the network and goes to the terminal: an escape sequence is no version
            case .outdated(let new, _) where new.rangeOfCharacter(from: .controlCharacters) != nil: reasons.append(.noFeed)
            case .outdated(let new, let via) where via != .sparkle && appcast?.excludes(new, system: systemVersion, arm: isAppleSilicon) == true:
                reasons.append(.noFeedVersion)
            case .unknown(let reason): reasons.append(reason)
            default: return answer
            }
        }
        return .unknown(reasons[0])
    }

    private static var systemVersion: String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
    }

    /// The Mac's chip, also when macup itself runs under Rosetta.
    private static var isAppleSilicon: Bool {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }
}
