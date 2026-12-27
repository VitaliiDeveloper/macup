import Foundation

struct AppInventory: Encodable {
    enum IncompleteReason: String, Encodable {
        case unverified
        case runningLink = "running_link"
        case processesUnavailable = "processes_unavailable"
        case noRoots = "no_roots"
    }

    struct UnverifiedPath: Error {
        let path: String
        var reason: IncompleteReason = .unverified

        func message(_ i18n: I18n) -> String {
            let quoted = AppInventory.singleLine(JSON.quoted(path))
            if reason == .runningLink {
                return i18n.format("A running process uses the link %s.", quoted)
            }
            // macOS privacy protection answers EPERM where ordinary permissions answer EACCES.
            if access(path, R_OK) != 0, errno == EPERM {
                return i18n.translate("The app inventory is incomplete.") + " " + i18n.format(Leftovers.unreadable, quoted)
            }
            return i18n.format("The app inventory is incomplete. Could not verify %s.", quoted)
        }
    }

    enum Refusal: String, Error {
        case incomplete = "The app inventory is incomplete. Run macup storage apps for details."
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
    private(set) var incomplete = false
    private(set) var incompleteReason: IncompleteReason?
    private(set) var incompletePath: String?
    var skippedLinkedFolders = [String]()

    var issue: UnverifiedPath? {
        incompletePath.map { UnverifiedPath(path: $0, reason: incompleteReason ?? .unverified) }
    }

    mutating func markIncomplete(_ error: Error? = nil, at path: String? = nil, reason: IncompleteReason = .unverified) {
        guard !incomplete else { return }
        let failure = error as? UnverifiedPath
        incomplete = true
        incompleteReason = failure?.reason ?? reason
        incompletePath = failure?.path ?? path
    }

    // JSON leaves C1 controls, bidirectional marks and Unicode line separators unescaped.
    private static func singleLine(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            if scalar.properties.isBidiControl || scalar.properties.generalCategory == .control || scalar == "\u{2028}" || scalar == "\u{2029}" {
                result += String(format: "\\u%04x", scalar.value)
            } else { result.unicodeScalars.append(scalar) }
        }
        return result
    }

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return Self.singleLine(String(decoding: try encoder.encode(self), as: UTF8.self))
    }

    func text(_ i18n: I18n) -> String {
        var lines = [String]()
        if let issue { lines.append(issue.message(i18n)) }
        else if incompleteReason == .processesUnavailable { lines.append(i18n.translate("Could not check which apps are running.")) }
        else if incompleteReason == .noRoots { lines.append(i18n.translate("No Applications folders were specified.")) }
        else if incomplete { lines.append(i18n.translate("The app inventory is incomplete.")) }
        for path in skippedLinkedFolders { lines.append(i18n.format("Skipped linked folder %s", JSON.quoted(path))) }
        if apps.isEmpty && !incomplete { lines.append(i18n.translate("No installed apps found.")) }
        for app in apps {
            lines.append("\(JSON.quoted(app.path))  \(JSON.text(app.bundleID))")
            if !app.vendor.isEmpty { lines.append("  " + i18n.format("Vendor group %s", app.vendor)) }
            if let running = app.running { lines.append("  " + i18n.translate(running ? "Running" : "Not running")) }
            else { lines.append("  " + i18n.translate("Running state unknown")) }
            if app.protected { lines.append("  " + i18n.translate("Protected or unsupported app")) }
            if let path = app.unverifiedPath {
                lines.append("  " + i18n.format("Could not check the vendor folder %s. macup cannot move this app to the Trash.", JSON.quoted(path)))
            }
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
        return lines.map(Self.singleLine).joined(separator: "\n")
    }
}
