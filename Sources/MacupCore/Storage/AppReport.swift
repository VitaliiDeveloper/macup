import Foundation

struct AppInventory: Encodable {
    struct UnverifiedPath: Error {
        let path: String

        func message(_ i18n: I18n) -> String {
            // macOS privacy protection answers EPERM where ordinary permissions answer EACCES.
            if access(path, R_OK) != 0, errno == EPERM {
                return i18n.translate(Refusal.incomplete.rawValue) + " " + i18n.format(Leftovers.unreadable, JSON.quoted(path))
            }
            return i18n.format("The app inventory is incomplete. Could not verify %s.", JSON.quoted(path))
        }
    }

    enum Refusal: String, Error {
        case incomplete = "The app inventory is incomplete."
        case running = "The app appears to be running. Quit it and try again."
        case protected = "The app is protected or unsupported."
        case service = "A privileged service may be associated with the app."
        case uninstaller = "A vendor uninstaller was found."
        case unverified = "The app or its contents could not be verified."
        case related = "The related data could not be verified for this app."
    }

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
        var unverifiedPath: String?

        var refusal: Refusal? {
            if protected { return .protected }
            if unverifiedPath != nil { return .incomplete }
            guard let running else { return .incomplete }
            if running { return .running }
            if !privilegedServices.isEmpty { return .service }
            if !uninstallers.isEmpty { return .uninstaller }
            return nil
        }

        var reviewable: Bool { refusal == nil }
    }

    var apps = [App]()
    var incomplete = false
    var incompletePath: String?
    var skippedLinkedFolders = [String]()

    mutating func markIncomplete(_ error: Error? = nil, at path: String? = nil) {
        incomplete = true
        if incompletePath == nil { incompletePath = (error as? UnverifiedPath)?.path ?? path }
    }

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    func text(_ i18n: I18n) -> String {
        var lines = [String]()
        if let incompletePath { lines.append(UnverifiedPath(path: incompletePath).message(i18n)) }
        else if incomplete { lines.append(i18n.translate(Refusal.incomplete.rawValue)) }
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
