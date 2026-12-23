import Foundation

/// An app in the apps folders, with what its Info.plist says; a value it does not give is empty.
public struct InstalledApp: Equatable {
    /// Who updates it: the App Store, Homebrew, macOS, or the app itself.
    public enum Origin: String { case appStore = "app_store", homebrew, apple, own }

    public var name: String
    public var path: String
    public var id = ""
    /// CFBundleShortVersionString, or CFBundleVersion without one.
    public var version = ""
    /// CFBundleVersion: what a Sparkle feed is compared with.
    public var build = ""
    /// SUFeedURL.
    public var feed = ""
    /// From app-update.yml, when the app has one.
    var electron: ElectronFeed?
    public var origin = Origin.own

    /// "1.62.1 (93741)" is shown and compared as 1.62.1.
    var number: String { version.split(separator: " ").first.map(String.init) ?? "" }

    static func isSecure(_ url: String) -> Bool { url.lowercased().hasPrefix("https://") }
}

struct AppScan {
    var inventory: (apps: [InstalledApp], unreadable: [String])?
    var feedTimeouts = 0
}

extension Updates {
    /// The apps in the apps folders, by name, and the folders that could not be read to the end. Links count, as for the
    /// leftovers of deleted apps.
    static func installedApps(_ run: Run, catalog: CaskCatalog? = nil) -> (apps: [InstalledApp], unreadable: [String]) {
        if run.appScan.inventory == nil {
            var apps: [InstalledApp] = [], unreadable: [String] = []
            for folder in run.env.apps.split(separator: ":").map(String.init) where Run.isDirectory(folder) {
                let found = Files.find(run, ["-L", folder, "-maxdepth", "3", "-type", "d", "-name", "*.app", "-prune"])
                if found.status != 0 { unreadable.append(folder) }
                apps += found.lines.map(installedApp)
            }
            run.appScan.inventory = (apps.sorted { Names.codePointOrder($0.name, $1.name) }, unreadable)
        }
        guard let found = run.appScan.inventory else { return ([], []) }
        guard let catalog else { return found }
        let apps = found.apps.map { app in
            var app = app
            if app.origin != .appStore, catalog.installed(app.path, id: app.id) { app.origin = .homebrew }
            return app
        }
        return (apps, found.unreadable)
    }

    private static func installedApp(_ path: String) -> InstalledApp {
        let file = (path as NSString).lastPathComponent, contents = path + "/Contents"
        let data = FileManager.default.contents(atPath: contents + "/Info.plist") ?? Data()
        let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] ?? [:]
        let id = info["CFBundleIdentifier"] as? String ?? ""
        let origin: InstalledApp.Origin = Run.isDirectory(contents + "/_MASReceipt") ? .appStore : id.hasPrefix("com.apple.") ? .apple : .own
        return InstalledApp(name: String(file.dropLast(4)), path: path, id: id,
                            version: bundleVersion(info, ["CFBundleShortVersionString", "CFBundleVersion"]), build: bundleVersion(info, ["CFBundleVersion"]),
                            feed: info["SUFeedURL"] as? String ?? "", electron: (try? String(contentsOfFile: contents + "/Resources/app-update.yml", encoding: .utf8)).map { ElectronFeed($0) }, origin: origin)
    }

    /// The first of these keys with a value, as Python's `str()` prints it: a version may be a number in the plist.
    private static func bundleVersion(_ info: [String: Any], _ keys: [String]) -> String {
        for key in keys {
            switch info[key] {
            case let text as String where !text.isEmpty: return text
            case let number as NSNumber where number.doubleValue != 0:
                if CFGetTypeID(number) == CFBooleanGetTypeID() { return "True" }
                return CFNumberIsFloatType(number) ? JSONValue.number("\(number.doubleValue)").pythonString : number.stringValue
            default: continue
            }
        }
        return ""
    }
}
