import Darwin
import Foundation

/// App Store apps through mas or Apple's lookup, and how versions are compared.
extension Updates {
    static func appStore(_ run: Run) {
        let out = run.out, shell = run.shell
        guard shell.have("mas") else {
            // without --events the run says what it always said; another program gets Apple's answer instead
            if run.events != nil, shell.have("curl") { return lookUp(run) }
            out.info("App Store apps aren't checked: brew install mas")
            return
        }
        out.step("App Store")
        // "497799835 Xcode (27.1 → 27.2)": the id for mas, the rest for people
        let answer = timedOutput(run, 180, ["mas", "outdated"])
        let outdated = Bash.substitution(Bash.lines(answer.text).map(masLine).joined(separator: "\n"))
        run.source("app_store", answer.status == 124 || (answer.status != 0 && outdated.isEmpty) ? "unavailable" : "ok")
        if run.events != nil { for line in Bash.lines(outdated) { if let update = appStoreUpdate(run, masLine: line) { run.found(update) } } }
        let count = Run.count(outdated)
        let names = Bash.lines(outdated).map { line in
            line.unicodeScalars.firstIndex(of: " ").map { String(line.unicodeScalars[line.unicodeScalars.index(after: $0)...]) } ?? line
        }.joined(separator: "\n")   // cut -d' ' -f2-
        guard count > 0 else { out.ok("App Store: up to date"); return }
        guard run.updates else {
            out.warn("App Store: updates: %s", String(count))
            run.lines(names)
            return
        }
        out.info("App Store: updates: %s", String(count))
        run.lines(names)
        var log = run.log
        log.runSeconds = log.stepSeconds.saturatingTimes(4)   // an Xcode download alone can take longer than any other step
        var number = 0
        for line in Bash.lines(outdated) {
            let words = read(line, 2), id = words[0], app = words[1]
            guard !id.isEmpty else { continue }
            number += 1
            // mas runs itself through sudo, which would ask a bare "Password:" in the middle of the step line
            if !shell.sudoCached {
                var given = Terminal.available
                if given {
                    out.write(out.colors.cl)
                    given = shell.askSudo("  " + Bash.substitution(out.i18n.translate("Mac password to install App Store updates:")) + " ")
                }
                guard given else {
                    out.err("App Store: updates not installed: %s — they need your Mac password", String(count - number + 1))
                    break
                }
                run.sudo.asked = true
            }
            // sudo forgets the password after 5 minutes and one install (Xcode) takes longer, so it would ask again for the next app
            run.sudo.keepAlive()
            let outside = shell.vars["RUN_SECS"]
            shell.vars["RUN_SECS"] = String(log.runSeconds ?? log.stepSeconds)   // bash's `RUN_SECS=… tick` exports it to mas
            let status = shell.tick("App Store \(number)/\(count): \(app)", ["mas", "upgrade", id], log: log, output: out)
            shell.vars["RUN_SECS"] = outside
            if status == 0 {
                out.ok("%s: %s", "App Store", app)
                run.doneUpdate("%s: %s", "App Store", app)
            } else {
                out.err("App Store: updates not installed: %s — open the App Store", app)
            }
        }
        run.sudo.stop()
    }

    /// One line `masLine` made, "497799835 Xcode (27.1 → 27.2)", as an update; the app's bundle when an apps folder has it.
    static func appStoreUpdate(_ run: Run, masLine line: String) -> UpdateItem? {
        guard let space = line.firstIndex(of: " ") else { return nil }
        var name = String(line[line.index(after: space)...]), from = "", to = ""
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            let versions = name[open.upperBound..<name.index(before: name.endIndex)].components(separatedBy: " → ")
            if versions.count == 2 {
                (from, to) = (versions[0], versions[1])
                name = String(name[..<open.lowerBound])
            }
        }
        guard !name.isEmpty else { return nil }
        return UpdateItem(source: "app_store", name: name, from: from, to: to, path: appBundle(run, name) ?? "")
    }

    static func appBundle(_ run: Run, _ name: String) -> String? {
        run.env.apps.split(separator: ":").map { "\($0)/\(name).app" }.first(where: Run.isDirectory)
    }

    /// Without mas: Apple's public lookup by bundle id gives the newest version of each App Store app. It does not know every
    /// app; one it does not answer for is never called up to date, it is named in `not_compared`.
    static func lookUp(_ run: Run) {
        let out = run.out
        out.step("App Store")
        var behind: [UpdateItem] = [], unknown: [String] = [], answered = 0
        let apps = appStoreApps(run), country = storeCountry(Locale.current.region?.identifier)
        for app in apps {
            let answer = timedOutput(run, 30, ["curl", "-fsS", "--max-time", "20", lookupURL(bundleID: app.id, country: country)])
            guard answer.status == 0 else {
                // offline: no need to wait out the time limit once for every app
                if answered == 0 { break }
                unknown.append(app.name)
                continue
            }
            answered += 1
            guard let newest = lookupVersion(answer.text) else { unknown.append(app.name); continue }
            if isNewer(newest, than: app.version) { behind.append(UpdateItem(source: "app_store", name: app.name, from: app.version, to: newest, path: app.path)) }
        }
        if !apps.isEmpty, answered == 0 {
            run.source("app_store", "offline")
            out.info("%s: could not check for updates", "App Store")
            return
        }
        run.source("app_store", "ok")
        run.notCompared += unknown
        for update in behind { run.found(update) }
        if !behind.isEmpty {
            out.warn("App Store: updates: %s", String(behind.count))
            run.lines(behind.map { "\($0.name) (\($0.from) → \($0.to))" }.joined(separator: "\n"))
        } else if unknown.isEmpty {
            out.ok("App Store: up to date")
        }
    }

    /// The apps in the apps folders that came from the App Store: name, bundle, bundle id and version.
    static func appStoreApps(_ run: Run) -> [(name: String, path: String, id: String, version: String)] {
        var found: [(name: String, path: String, id: String, version: String)] = []
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        for folder in run.env.apps.split(separator: ":").map(String.init) where Run.isDirectory(folder) {
            for entry in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted(by: Names.codePointOrder) where entry.hasSuffix(".app") {
                let path = folder + "/" + entry
                guard Run.isDirectory(path + "/Contents/_MASReceipt"), let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"),
                      let info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                      let id = info["CFBundleIdentifier"] as? String, !id.isEmpty, id.unicodeScalars.allSatisfy(allowed.contains) else { continue }
                let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""
                guard !version.isEmpty else { continue }
                found.append((String(entry.dropLast(4)), path, id, version))
            }
        }
        return found
    }

    /// The App Store of the Mac's region; the US one when the region is unknown or no country (001 is the world).
    static func storeCountry(_ region: String?) -> String {
        guard let region, region.unicodeScalars.count == 2,
              region.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) || ("a"..."z").contains($0) }) else { return "us" }
        return region.lowercased()
    }

    static func lookupURL(bundleID: String, country: String) -> String {
        "https://itunes.apple.com/lookup?bundleId=\(bundleID)&country=\(country)"
    }

    /// The version in an answer of Apple's lookup; nil when it knows no such app.
    static func lookupVersion(_ text: String) -> String? {
        guard let answer = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let results = answer["results"] as? [[String: Any]], let version = results.first?["version"] as? String, !version.isEmpty else { return nil }
        return version
    }

    /// The numbers of the versions compared one by one, as for the apps behind Homebrew's catalog.
    static func isNewer(_ version: String, than other: String) -> Bool {
        versionKey(other).lexicographicallyPrecedes(versionKey(version))
    }

    /// `sed -E 's/^ +//; s/ +/ /g; s/ -> / → /'`
    static func masLine(_ line: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in line.unicodeScalars where !(scalar == " " && (out.isEmpty || out.last == " ")) { out.append(scalar) }
        let text = String(out)
        guard let arrow = text.range(of: " -> ") else { return text }
        return text.replacingCharacters(in: arrow, with: " → ")
    }

    /// `[int(x) for x in re.findall(r"\d+", version)]`, each number as its digits without leading zeros, compared by length first;
    /// zeros at the end are left out, so 2.0 is 2.0.0.
    static func versionKey(_ version: String) -> [VersionNumber] {
        var numbers: [VersionNumber] = [], digits: [UInt32] = []
        for scalar in version.unicodeScalars + [" "] {
            if scalar.properties.numericType == .decimal, let value = scalar.properties.numericValue {
                digits.append(UInt32(value))
            } else if !digits.isEmpty {
                numbers.append(VersionNumber(digits: Array(digits.drop(while: { $0 == 0 }))))
                digits = []
            }
        }
        while numbers.last?.digits.isEmpty == true { numbers.removeLast() }
        return numbers
    }

    struct VersionNumber: Comparable {
        let digits: [UInt32]
        static func < (left: VersionNumber, right: VersionNumber) -> Bool {
            left.digits.count != right.digits.count ? left.digits.count < right.digits.count : left.digits.lexicographicallyPrecedes(right.digits)
        }
    }
}
