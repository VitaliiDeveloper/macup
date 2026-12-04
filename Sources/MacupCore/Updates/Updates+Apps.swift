import Darwin
import Foundation

/// App Store apps through mas, and apps from a download that are behind Homebrew's cask catalog.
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


    /// Apps installed from a download update themselves; macup only says which are behind the Homebrew catalog.
    static func apps(_ run: Run) {
        let out = run.out, label = "Apps outside Homebrew and the App Store"
        out.step(label)
        let catalog = run.env.cacheDir + "/cask.json", fresh = catalog + ".new"
        try? FileManager.default.createDirectory(atPath: run.env.cacheDir, withIntermediateDirectories: true)
        // -z: downloads the catalog (about 20 MB) only when it changed; a failed download keeps the last copy
        let ifNewer = Files.hasContent(catalog) ? ["-z", catalog] : []
        let curl = ["curl", "-fsSL", "--compressed", "--max-time", "60"] + ifNewer + ["-o", fresh, "https://formulae.brew.sh/api/cask.json"]
        if run.shell.tl(0, curl, stderr: .null) == 0, Files.hasContent(fresh) { rename(fresh, catalog) }
        unlink(fresh)
        guard Files.hasContent(catalog), let (checked, behind, updates) = appsBehind(run, catalog) else {
            run.source("app", Files.hasContent(catalog) ? "unavailable" : "offline")
            out.warn("%s: could not check for updates", out.i18n.translate(label))
            return
        }
        run.source("app", "ok")
        for update in updates { run.found(update) }
        if !behind.isEmpty {
            // the names go into the warning itself: the summary shows warnings without their detail lines
            let names = behind.map { $0.replacing(#/ [^ ]+ → [^ ]+$/#, with: "") }
            out.warn("Apps with a newer version: %s (%s) — open or restart them to update", String(behind.count), names.joined(separator: ",").replacingOccurrences(of: ",", with: ", "))
            run.lines(behind.joined(separator: "\n"))
        } else if checked > 0 {
            out.ok("Apps outside Homebrew and the App Store: up to date (%s checked)", String(checked))
        }
    }

    /// 2.9's inline Python: how many apps were compared with the catalog, and "App have → new" for those behind it.
    /// nil where Python would stop with an error.
    static func appsBehind(_ run: Run, _ catalog: String) -> (checked: Int, behind: [String], updates: [UpdateItem])? {
        // a brew that does not answer leaves its casks unknown: they would all look like apps outside Homebrew
        guard let listed = run.shell.capture(["brew", "list", "--cask"], seconds: run.probeSeconds) else { return nil }
        let brewed = Set(listed.output.split(whereSeparator: \.isWhitespace).map(String.init))
        var casks: [JSONValue] = []
        switch JSONValue.parse(file: catalog) {
        case .array(let items)?: casks = items
        case .string("")?: break   // Python iterates nothing in these
        case .object(let entries)? where entries.isEmpty: break
        default: return nil
        }
        // app name → (token, version) of each cask that installs it, as code points: a name is a key exactly as Python has it
        var byApp: [[Unicode.Scalar]: [(token: String, version: String)]] = [:]
        for cask in casks {
            guard case .object = cask, let token = cask["token"]?.string else { return nil }
            if token.contains("@") { continue }   // beta and other channels of the same app
            var artifacts: [JSONValue] = []
            switch cask["artifacts"] {
            case .array(let items)?: artifacts = items
            case nil, .string("")?: break   // Python iterates nothing in these
            case .object(let entries)? where entries.isEmpty: break
            default: return nil
            }
            let version = String((cask["version"] ?? .string("")).pythonString.split(separator: ",", omittingEmptySubsequences: false).first ?? "")
            for artifact in artifacts {
                guard case .object = artifact else { return nil }
                var app: String?
                switch artifact["app"] {
                case .array(let names)?: app = names.first?.string
                case .string(let name)? where !name.isEmpty: app = String(name.unicodeScalars.first!)
                case let other? where other.isTruthy: return nil
                default: break
                }
                if let app { byApp[Array(app.unicodeScalars), default: []].append((token, version)) }
            }
        }
        // brew upgrade covers casks brew installed; two casks with one app name and different versions are different apps (Telegram)
        var latest: [[Unicode.Scalar]: String] = [:]
        for (app, found) in byApp where !found.contains(where: { brewed.contains($0.token) }) && Set(found.map { Array($0.version.unicodeScalars) }).count == 1 {
            latest[app] = found[0].version
        }
        var checked = 0, behind: [String] = [], updates: [UpdateItem] = []
        for folder in ["/Applications", run.env.home + "/Applications"] where Run.isDirectory(folder) {
            guard let names = (try? FileManager.default.contentsOfDirectory(atPath: folder))?.sorted(by: Names.codePointOrder) else { return nil }
            for name in names {
                let path = folder + "/" + name
                guard let new = latest[Array(name.unicodeScalars)], !Run.isDirectory(path + "/Contents/_MASReceipt") else { continue }
                guard let data = FileManager.default.contents(atPath: path + "/Contents/Info.plist"),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else { continue }
                guard let info = plist as? [String: Any] else { return nil }
                let have = String(bundleVersion(info).split(separator: " ", omittingEmptySubsequences: false).first ?? "")
                if have.isEmpty || new == "latest" { continue }
                checked += 1
                if versionKey(have).lexicographicallyPrecedes(versionKey(new)) {
                    let app = String(String.UnicodeScalarView(name.unicodeScalars.dropLast(4)))
                    behind.append("\(app) \(have) → \(new)")
                    updates.append(UpdateItem(source: "app", name: app, from: have, to: new, path: path))
                }
            }
        }
        return (checked, behind, updates)
    }

    /// `str(CFBundleShortVersionString or CFBundleVersion or "")`
    private static func bundleVersion(_ info: [String: Any]) -> String {
        for key in ["CFBundleShortVersionString", "CFBundleVersion"] {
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

    /// `[int(x) for x in re.findall(r"\d+", version)]`, each number as its digits without leading zeros, compared by length first.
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
        return numbers
    }

    struct VersionNumber: Comparable {
        let digits: [UInt32]
        static func < (left: VersionNumber, right: VersionNumber) -> Bool {
            left.digits.count != right.digits.count ? left.digits.count < right.digits.count : left.digits.lexicographicallyPrecedes(right.digits)
        }
    }
}
