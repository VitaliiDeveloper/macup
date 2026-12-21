import Foundation

/// Where an Electron app looks for its updates, as electron-updater reads its app-update.yml.
struct ElectronFeed: Equatable {
    /// The file that names the newest version; empty when the app uses a service macup does not read.
    var url = ""
    var source = AppAnswer.Source.electron
}

extension ElectronFeed {
    init(_ config: String) {
        let fields = Self.fields(config), file = (fields["channel"] ?? "latest") + "-mac.yml"
        switch fields["provider"] {
        case "generic":
            guard let server = fields["url"], !server.isEmpty else { return }
            url = server + (server.hasSuffix("/") ? "" : "/") + file
        case "github" where ["github.com", nil].contains(fields["host"]):
            let names = [fields["owner"] ?? "", fields["repo"] ?? ""]
            guard names.allSatisfy({ $0.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil }) else { return }
            // the file, not GitHub's API: electron-updater avoids the API too, for its limit of 60 requests an hour.
            // "latest" is never a draft or a prerelease
            (url, source) = ("https://github.com/\(names.joined(separator: "/"))/releases/latest/download/\(file)", .github)
        default: break
        }
    }

    /// The version in a latest-mac.yml; nil when it is no such file.
    static func version(_ data: Data) -> String? {
        fields(String(decoding: data, as: UTF8.self))["version"].flatMap { Updates.versionKey($0).isEmpty ? nil : $0 }
    }

    /// The `key: value` lines that belong to no list or group: both files keep what macup needs there.
    private static func fields(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) where line.first?.isLetter == true {
            guard let colon = line.range(of: ": ") else { continue }
            fields[String(line[..<colon.lowerBound])] = line[colon.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
        }
        return fields
    }

    func answer(_ app: InstalledApp, newest: String) -> AppAnswer {
        let have = app.number
        guard !have.isEmpty else { return .unknown(.noVersion) }
        if Self.isNewer(newest, than: have) { return .outdated(to: newest, via: source) }
        return Self.isNewer(have, than: newest) ? .unknown(.olderFeed) : .current(via: source)
    }

    /// As semver: 2.0.0-beta.3 comes before 2.0.0.
    private static func isNewer(_ version: String, than other: String) -> Bool {
        func parts(_ text: String) -> (String, String) {
            let version = text.prefix { $0 != "+" }
            let number = version.prefix { $0 != "-" }
            return (String(number), String(version.dropFirst(number.count)))
        }
        return Updates.isNewer(parts(version), than: parts(other))
    }
}
