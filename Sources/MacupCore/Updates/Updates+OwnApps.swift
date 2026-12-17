import Foundation

/// What is known about the newest version of an app that updates itself.
public enum AppAnswer: Equatable {
    /// Where the newest version was read.
    public enum Source: String {
        case cask

        var text: String { "Homebrew catalog" }
    }

    /// Why there is no answer: `rawValue` for --json, `text` for people.
    public enum Reason: String {
        case noVersion = "no_version", notInCatalog = "not_in_catalog", severalCasks = "several_casks", noCatalogVersion = "no_catalog_version", olderSource = "older_source"

        var text: String {
            switch self {
            case .noVersion: "the app does not say its version"
            case .notInCatalog: "not in the Homebrew catalog"
            case .severalCasks: "the Homebrew catalog has several apps with this name"
            case .noCatalogVersion: "the Homebrew catalog gives no version for it"
            case .olderSource: "the Homebrew catalog is behind the installed version"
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
        guard let catalog = CaskCatalog.download(run) else {
            run.source("app", Files.hasContent(CaskCatalog.path(run)) ? "unavailable" : "offline")
            out.warn("%s: could not check for updates", out.i18n.translate(label))
            return
        }
        run.source("app", "ok")
        let found = installedApps(run, brewed: catalog.brewed)
        run.apps = found.apps.map { ($0, $0.origin == .own ? catalog.answer($0) : nil) }
        for folder in found.unreadable { out.info("Part of %s can't be read: some apps may be missing here", run.env.paths.tildify(folder)) }

        var behind: [(update: UpdateItem, via: AppAnswer.Source)] = [], current: [String] = [], unknown: [String] = []
        for (app, answer) in run.apps {
            switch answer {
            case .outdated(let new, let via)?: behind.append((UpdateItem(source: "app", name: app.name, from: app.number, to: new, path: app.path), via))
            case .current?: current.append("\(app.name) \(app.number)")
            case .unknown(let reason)?: unknown.append("\(app.name) — \(out.i18n.translate(reason.text))")
            case nil: break
            }
        }
        for (update, _) in behind { run.found(update) }
        if !behind.isEmpty {
            // the names go into the warning itself: the summary shows warnings without their detail lines
            out.warn("Apps with a newer version: %s (%s) — open or restart them to update", String(behind.count), behind.map(\.update.name).joined(separator: ", "))
            run.lines(behind.map { update, via in
                "\(update.name) \(update.from) → \(update.to)" + (run.arguments.apps ? " (\(out.i18n.translate(via.text)))" : "")
            }.joined(separator: "\n"))
        }
        guard run.arguments.apps else {
            if behind.isEmpty, !current.isEmpty { out.ok("Apps outside Homebrew and the App Store: up to date (%s checked)", String(current.count)) }
            return
        }
        if !current.isEmpty {
            out.ok("Up to date: %s", String(current.count))
            for app in current { out.mdonly(app) }
        }
        if !unknown.isEmpty {
            out.info("Unknown: %s", String(unknown.count))
            for app in unknown { out.sub(app) }
        }
        func count(_ origin: InstalledApp.Origin) -> String { String(run.apps.filter { $0.app.origin == origin }.count) }
        out.info("App Store apps: %s, Homebrew: %s, Apple: %s — macup check looks at these", count(.appStore), count(.homebrew), count(.apple))
    }
}
