import Foundation

struct AppInventory: Encodable {
    struct Related: Encodable {
        enum Kind: String, Encodable { case data, vendor, shared }
        let path: String
        let kind: Kind
        var selectable: Bool
    }

    struct App: Encodable {
        let path: String
        let bundleID: String
        let vendor: String
        var executable = ""
        var running: Bool?
        var protected: Bool
        var privilegedServices = [String]()
        var uninstallers = [String]()
        var related = [Related]()

        var reviewable: Bool {
            !protected && running == false && privilegedServices.isEmpty && uninstallers.isEmpty
        }
    }

    var apps = [App]()
    var incomplete = false
    var skippedLinkedFolders = [String]()

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    func text(_ i18n: I18n) -> String {
        var lines = [String]()
        if incomplete { lines.append(i18n.translate("App inventory is incomplete. Some actions may be unavailable.")) }
        for path in skippedLinkedFolders { lines.append(i18n.format("Skipped linked folder %s", JSON.quoted(path))) }
        if apps.isEmpty && !incomplete { lines.append(i18n.translate("No installed apps found.")) }
        for app in apps {
            lines.append("\(JSON.quoted(app.path))  \(JSON.text(app.bundleID))")
            if !app.vendor.isEmpty { lines.append("  " + i18n.format("Vendor group %s", app.vendor)) }
            if let running = app.running { lines.append("  " + i18n.translate(running ? "Running" : "Not running")) }
            else { lines.append("  " + i18n.translate("Running state unknown")) }
            if app.protected { lines.append("  " + i18n.translate("Protected or unsupported app")) }
            for path in app.privilegedServices { lines.append("  " + i18n.format("Privileged service %s", JSON.quoted(path))) }
            for path in app.uninstallers { lines.append("  " + i18n.format("Vendor uninstaller %s", JSON.quoted(path))) }
            for item in app.related {
                let label: String
                switch item.kind {
                case .shared: label = i18n.translate("Shared container")
                case .vendor: label = i18n.translate("Vendor data")
                case .data: label = i18n.translate(item.selectable ? "Optional app data" : "App data")
                }
                lines.append("  \(label)  \(JSON.quoted(item.path))")
            }
        }
        return lines.joined(separator: "\n")
    }
}
