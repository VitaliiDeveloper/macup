import Foundation

/// One thing a check looked at, as data for another program (docs/events.md): an id it has its own words for, the
/// part of the check, a state and the values of that id. The terminal line says the same in words.
public struct Health {
    public enum State: String { case ok, warn, fail, unknown }

    public enum Value {
        case int(Int64)
        /// A number as a tool printed it; left out when it is none.
        case number(String)
        case text(String)
        case names([String])
    }

    public var id: String
    public var part: String
    public var state: State
    public var values: [(String, Value)] = []

    /// The part each id belongs to.
    static let parts: [String: String] = [
        "uptime": "mac", "disk": "mac", "disk_health": "mac", "memory": "mac", "battery": "mac", "crashes": "mac",
        "filevault": "protection", "firewall": "protection", "sip": "protection", "gatekeeper": "protection",
        "auto_updates": "protection", "time_machine": "protection", "startup_orphans": "cleanup",
    ]

    public var json: String {
        var out = "{\"id\":\"\(id)\",\"part\":\"\(part)\",\"state\":\"\(state.rawValue)\""
        for (key, value) in values {
            switch value {
            case .int(let number): out += ",\"\(key)\":\(number)"
            case .number(let text): if let number = Health.number(text) { out += ",\"\(key)\":\(number)" }
            case .text(let text): out += ",\"\(key)\":\"\(JSON.text(text))\""
            case .names(let names): out += ",\"\(key)\":" + JSON.texts(names)
            }
        }
        return out + "}"
    }

    /// "48" or "48.5" as a JSON number; nil for anything that is not a plain decimal number.
    static func number(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.range(of: #"^-?[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil, let value = Double(trimmed) else { return nil }
        return value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }
}

/// One update a check found: from macOS, the App Store or an app that updates itself.
public struct UpdateItem: Equatable {
    public var source: String
    public var name: String
    /// Empty when it is not known.
    public var from = ""
    public var to = ""
    /// The app's bundle; empty for macOS.
    public var path = ""
    /// For an app that updates itself, which source knew the version: `AppAnswer.Source`.
    public var via = ""

    public var json: String {
        var out = "{\"source\":\"\(source)\",\"name\":\"\(JSON.text(name))\""
        if !from.isEmpty { out += ",\"from\":\"\(JSON.text(from))\"" }
        if !to.isEmpty { out += ",\"to\":\"\(JSON.text(to))\"" }
        if !path.isEmpty { out += ",\"path\":\"\(JSON.text(path))\"" }
        if !via.isEmpty { out += ",\"via\":\"\(via)\"" }
        return out + "}"
    }
}

extension InstalledApp {
    /// No state for an app somebody else updates.
    func json(_ answer: AppAnswer?) -> String {
        var fields = [("name", name), ("path", path), ("id", id), ("version", version), ("origin", origin.rawValue)]
        switch answer {
        case .outdated(let new, let via)?: fields += [("state", "outdated"), ("to", new), ("via", via.rawValue)]
        case .current(let via)?: fields += [("state", "current"), ("via", via.rawValue)]
        case .unknown(let reason)?: fields += [("state", "unknown"), ("reason", reason.rawValue)]
        case nil: break
        }
        return "{" + fields.filter { !$0.1.isEmpty }.map { "\"\($0.0)\":\"\(JSON.text($0.1))\"" }.joined(separator: ",") + "}"
    }
}

extension JSON {
    static func texts(_ items: [String]) -> String { "[" + items.map { "\"" + text($0) + "\"" }.joined(separator: ",") + "]" }
}
