import Foundation

/// check.macos_updates: what `softwareupdate -l` lists; macup never installs it.
extension Updates {
    static func macOS(_ run: Run) {
        let out = run.out
        out.step("Looking for macOS updates (up to a minute)")
        let limit = 240
        let listed = timedOutput(run, limit, ["softwareupdate", "-l"], errors: true)
        func after(_ prefix: String) -> [String] { lines(listed.text, after: prefix, utf8: run.env.utf8Locale) }
        let labels = Bash.substitution(after("* Label: ").map { $0 + "\n" }.joined())
        // a Label is an id ("Command Line Tools for Xcode 27.2-27.2"); some Titles carry no version ("Safari")
        let titles = Bash.substitution(after("Title: ").map { title($0) + "\n" }.joined())
        if listed.status == 124 {
            run.source("macos", "unavailable")
            out.warn("%s: no answer in %s seconds, skipped", "softwareupdate", String(limit))
        } else if labels.isEmpty, listed.status != 0 || saysOffline(listed.text) {
            run.source("macos", "offline")
            out.info("macOS updates: could not check (no connection to Apple's server?)")
        } else if labels.isEmpty {
            run.source("macos", "ok")
            out.ok("macOS: up to date")
        } else {
            run.source("macos", "ok")
            if run.events != nil {
                for update in macOSUpdates(listed.text, current: Checks.output(run, ["sw_vers", "-productVersion"]), utf8: run.env.utf8Locale) { run.found(update) }
            }
            out.warn("macOS: updates available — System Settings → General → Software Update")
            run.lines(titles.isEmpty ? labels : titles)
        }
    }

    /// The rest of each line of `softwareupdate -l` that starts with the prefix after its blanks.
    static func lines(_ text: String, after prefix: String, utf8: Bool) -> [String] {
        Bash.lines(text).compactMap { line in
            let rest = Substring(line).unicodeScalars.drop(while: { Config.isSpace($0, utf8: utf8) })
            return rest.starts(with: prefix.unicodeScalars) ? String(rest.dropFirst(prefix.unicodeScalars.count)) : nil
        }
    }

    /// Each update `softwareupdate -l` lists: the name and version of its Title (the Label when there is none), and for macOS
    /// itself the version it has now.
    static func macOSUpdates(_ text: String, current: String, utf8: Bool) -> [UpdateItem] {
        let titles = lines(text, after: "Title: ", utf8: utf8)
        guard !titles.isEmpty else { return lines(text, after: "* Label: ", utf8: utf8).filter { !$0.isEmpty }.map { UpdateItem(source: "macos", name: $0) } }
        return titles.map { line in
            guard let separator = line.range(of: ", Version: ", options: .literal) else { return UpdateItem(source: "macos", name: line) }
            let name = String(line[..<separator.lowerBound])
            let version = String(String.UnicodeScalarView(line[separator.upperBound...].unicodeScalars.prefix { $0 != "," }))
            return UpdateItem(source: "macos", name: name, from: name.hasPrefix("macOS") ? current : "", to: version)
        }
    }

    /// awk -F', Version: ' '{v=$2; sub(/,.*/, "", v); print (v == "" || index($1, v)) ? $1 : $1 " " v}'
    static func title(_ line: String) -> String {
        guard let separator = line.range(of: ", Version: ", options: .literal) else { return line }
        let name = String(line[..<separator.lowerBound])
        let version = String(String.UnicodeScalarView(line[separator.upperBound...].unicodeScalars.prefix { $0 != "," }))
        return version.isEmpty || name.range(of: version, options: .literal) != nil ? name : name + " " + version
    }

    /// grep -qiE 'error|could not|unable to|not connected|no internet|offline'
    static func saysOffline(_ text: String) -> Bool {
        let folded = String(String.UnicodeScalarView(text.unicodeScalars.map { ("A"..."Z").contains($0) ? Unicode.Scalar($0.value + 32)! : $0 }))
        return ["error", "could not", "unable to", "not connected", "no internet", "offline"].contains { folded.range(of: $0, options: .literal) != nil }
    }
}
