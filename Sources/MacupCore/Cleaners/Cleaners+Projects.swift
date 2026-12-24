import Foundation

/// Build folders of projects nobody touched, older patch versions of Node, Ruby and Python, old test browser builds.
extension Cleaners {
    static let artifactNames = ["node_modules", "Pods", ".build", ".dart_tool", ".next", "target", "build"]

    /// A folder counts only next to the file that makes it again (artifact_ok), never when git tracks files in it (a committed
    /// Pods), and never when it was built recently itself: someone still runs that project.
    static func staleBuildFolders(_ run: Run) {
        guard run.taskAllowed("clean.stale_node_modules") || run.taskAllowed("clean.stale_artifacts") else { return }
        run.out.step("Looking for stale build folders")
        let days = run.settings.staleProjectDays
        var modules = "", artifacts = ""
        // Claude Code worktrees are looked into as projects of their own: hidden folders are skipped below
        var roots = run.safePaths.projectRoots(), next = 0
        while next < roots.count {
            let root = roots[next]
            next += 1
            let pruned = Bash.lines(find(run, [root, "-maxdepth", "5", "-type", "d", "(", "-name", ".git", "-o", "-path", "*/.claude/worktrees"]
                                              + artifactNames.flatMap { ["-o", "-name", $0] } + [")", "-prune"]))
            for holder in pruned where Bash.ends(holder, "/.claude/worktrees") {
                roots += (sortedNames(holder) ?? []).map { holder + "/" + $0 }.filter { run.safePaths.worktreePath($0) && realFolder($0) }
            }
            let found = pruned.filter { !Bash.ends($0, "/.git") && !Bash.ends($0, "/.claude/worktrees") }
            let real = found.filter { !$0.isEmpty && SafePaths.artifactOK($0) }
            for folder in found where !folder.isEmpty {
                let relative = after(root, folder)
                if Bash.holds(Measure.parent(relative), "/.") || Bash.ends(relative, "/lib/node_modules") { continue }   // hidden, or a global npm install
                guard SafePaths.artifactOK(folder) else { continue }
                // any depth (src/app/components/x.tsx), but never inside build folders, where an install touches every file;
                // a folder only named like one (build/ with source, no build.gradle) is looked into
                let project = Measure.parent(folder)
                var pruned = ["-name", ".git", "-o", "-path", folder]
                for other in real where other.utf8.starts(with: (project + "/").utf8) { pruned += ["-o", "-path", other] }
                if !foundNone(run, [project, "("] + pruned + [")", "-prune", "-o", "-type", "f", "-mtime", "-\(days)"]) { continue }
                if !foundNone(run, [folder, "-maxdepth", "2", "-mtime", "-\(days)"]) { continue }
                // a committed node_modules (vendored packages) is not something npm install brings back
                guard run.shell.have("git"), !tracked(run, folder) else { continue }
                if base(folder) == "node_modules" { modules += folder + "\n" } else { artifacts += folder + "\n" }
            }
        }
        if !modules.isEmpty {
            run.register(task: "clean.stale_node_modules", level: 2,
                         label: format(run, "Stale node_modules (%s projects untouched for %s days; npm install brings them back)", String(Run.count(modules)), String(days)),
                         kb: run.kbl(modules), kind: .rm, paths: modules, keySource: itemsKey("stale_nm", modules))
        }
        guard !artifacts.isEmpty else { return }
        let count = Run.count(artifacts)
        var shown = commaList(Bash.lines(artifacts).prefix(4).filter { !$0.isEmpty }.map(run.env.paths.tildify))
        if count > 4 { shown += " +\(count - 4)" }
        run.register(task: "clean.stale_artifacts", level: 2,
                     label: format(run, "Stale build folders (%s, projects untouched for %s days; the next build makes them again): %s", String(count), String(days), shown),
                     kb: run.kbl(artifacts), kind: .rm, paths: artifacts, keySource: itemsKey("stale_art", artifacts))
    }

    /// Anything but Git's no-repository discovery error keeps the folder: tracked files, a repository git
    /// refuses to read, or a worktree whose record is gone ("not a git repository: <path>").
    static func tracked(_ run: Run, _ folder: String) -> Bool {
        let result = run.shell.timedCapture(run.log.stepSeconds, ["git", "-C", folder, "ls-files", "."], stdin: .null, errorsToo: true)
        if result.status == 0 { return !result.data.isEmpty }
        let message = String(decoding: result.data, as: UTF8.self)
        return result.status != 128 || !message.hasPrefix("fatal: not a git repository (or any ")
    }

    static let threeNumbers = try! NSRegularExpression(pattern: "[0-9]+\\.[0-9]+\\.[0-9]+")
    static let twoNumbersAlone = try! NSRegularExpression(pattern: "(^|[^0-9.])[0-9]+\\.[0-9]+([^0-9.]|$)")
    static let twoNumbers = try! NSRegularExpression(pattern: "[0-9]+\\.[0-9]+")
    static let versionFolder = try! NSRegularExpression(pattern: "^v?[0-9]+\\.[0-9]+\\.[0-9]+$")
    static let plainVersion = try! NSRegularExpression(pattern: "^[0-9]+\\.[0-9]+\\.[0-9]+$")
    static let buildFolder = try! NSRegularExpression(pattern: "^(.+)-([0-9][0-9.]*)$")

    /// Older patch versions of Node, Ruby, Python. The newest of each line stays, and so does every version named in a
    /// global setting or in a project's pin file (.nvmrc, .tool-versions, …).
    static func oldVersions(_ run: Run) {
        guard run.taskAllowed("clean.old_versions") else { return }
        let home = run.env.home
        var folders = [
            ("Node.js", "nvm", home + "/.nvm/versions/node", 1),
            ("Node.js", "fnm", home + "/.local/share/fnm/node-versions", 1),
            ("Node.js", "fnm", home + "/.fnm/node-versions", 1),
            ("Node.js", "Volta", home + "/.volta/tools/image/node", 1),
            ("Ruby", "rbenv", home + "/.rbenv/versions", 2),
            ("Python", "pyenv", home + "/.pyenv/versions", 2)
        ].filter { Run.isDirectory($0.2) }
        for (installs, manager) in [(home + "/.local/share/mise/installs", "mise"), (home + "/.asdf/installs", "asdf")] {
            for tool in Names.glob(installs, "*") where realFolder(tool) {
                let name = base(tool)
                folders.append((name, manager, tool, name == "node" ? 1 : 2))
            }
        }
        guard !folders.isEmpty, let source = pinSources(run) else { return }
        // " a b  ": as bash builds them, so a version is looked up the same way
        let pins = " " + Set(matches(threeNumbers, in: source)).sorted().map { $0 + " " }.joined() + " "
        // a pin without the patch ("20.5" in an .nvmrc) means the newest installed 20.5.x
        let minorPins = " " + Set(matches(twoNumbers, in: matches(twoNumbersAlone, in: source).joined(separator: "\n"))).sorted().map { $0 + " " }.joined() + " "
        for (tool, manager, folder, series) in folders {
            let old = olderVersions(run, folder, series, pins: pins, minorPins: minorPins)
            guard !old.isEmpty else { continue }
            let names = old.map { line -> String in
                guard let slash = line.unicodeScalars.lastIndex(of: "/") else { return line }
                return String(String.UnicodeScalarView(line.unicodeScalars[line.unicodeScalars.index(after: slash)...].drop { $0 == "v" }))
            }
            // a program started from one (an MCP server under an older node) has its binary open there
            run.register(task: "clean.old_versions", level: 2, label: format(run, "Older %s versions (%s): %s", tool, manager, commaList(names)),
                         kb: run.kbl(old.joined(separator: "\n")), kind: .rm, paths: old.joined(separator: "\n"), open: old.joined(separator: "\n"),
                         keySource: itemsKey("ver|\(folder)", old.joined(separator: "\n")))
        }
    }

    static func pinSources(_ run: Run) -> String? {
        let home = run.env.home
        var skipped = false
        func skip(_ message: String, _ path: String) {
            if !skipped { run.out.warn(message, run.env.paths.tildify(path)) }
            skipped = true
        }
        func text(_ path: String) -> String {
            var info = stat()
            guard stat(path, &info) == 0 else {
                if errno != ENOENT || Run.isSymlink(path) { skip("clean.old_versions skipped: could not read %s", path) }
                return ""
            }
            guard info.st_mode & S_IFMT == S_IFREG, let data = FileManager.default.contents(atPath: path) else {
                skip("clean.old_versions skipped: could not read %s", path)
                return ""
            }
            return String(decoding: data, as: UTF8.self) + "\n"
        }
        func found(_ arguments: [String]) -> [String] {
            guard let paths = findPaths(run, arguments) else {
                skip("clean.old_versions skipped: incomplete scan of %s", arguments[0])
                return []
            }
            return paths
        }
        var source = [".rbenv/version", ".pyenv/version", ".tool-versions", ".config/mise/config.toml"].map { text(home + "/" + $0) }.joined() + "\n"
        let aliases = home + "/.nvm/alias"
        if Run.isDirectory(aliases) { source += found([aliases, "-type", "f"]).map(text).joined() }
        // Volta's default Node; fnm's aliases and the version each open shell uses are links to the version folder
        source += text(home + "/.volta/tools/user/platform.json") + "\n"
        for link in [".local/share/fnm/aliases", ".fnm/aliases", ".local/state/fnm_multishells"].flatMap({ Names.glob(home + "/" + $0, "*") }) where Run.isSymlink(link) {
            source += ((try? FileManager.default.destinationOfSymbolicLink(atPath: link)) ?? "") + "\n"
        }
        // pipx, uv tools, poetry, pipenv, virtualenvwrapper, hatch
        let environments = [".local/pipx/venvs", ".local/share/uv/tools", "Library/Caches/pypoetry/virtualenvs", ".local/share/virtualenvs", ".virtualenvs",
                         "Library/Application Support/hatch/env/virtual"].map { home + "/" + $0 }.filter(Run.isDirectory)
        for folder in environments { source += found([folder, "-maxdepth", "3", "-name", "pyvenv.cfg"]).map(text).joined() }
        let roots = run.safePaths.projectRoots()
        func projectFiles(_ test: [String]) -> [String] {
            let files = roots.flatMap { found([$0, "-maxdepth", "4", "(", "-name", "node_modules", "-o", "-name", ".git", ")", "-prune", "-o", "(", "-type", "f", "-o", "-type", "l", ")"] + test) }
            guard files.count <= 2000 else {
                skip("clean.old_versions skipped: more than 2000 files at %s", files[2000])
                return []
            }
            return files
        }
        source += projectFiles(["(", "-name", ".nvmrc", "-o", "-name", ".node-version", "-o", "-name", ".ruby-version", "-o", "-name", ".python-version",
                                "-o", "-name", ".tool-versions", "-o", "-name", "mise.toml", "-o", "-name", ".mise.toml", "-o", "-name", "pyvenv.cfg", ")"]).map(text).joined()
        // package.json: "volta": {"node": "20.5.0"} and "engines": {"node": "20.5.0"}; never its dependency versions
        for file in projectFiles(["-name", "package.json"]) {
            let contents = text(file)
            if contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            guard let package = try? JSONSerialization.jsonObject(with: Data(contents.utf8)) as? [String: Any] else {
                skip("clean.old_versions skipped: invalid JSON in %s", file)
                return nil
            }
            for section in ["volta", "engines"] {
                if let version = (package[section] as? [String: Any])?["node"] as? String { source += version + "\n" }
            }
        }
        return skipped ? nil : source
    }

    /// old_versions: the older patch versions in a manager's folder that nothing pins; series 1 is per major, 2 per major.minor.
    static func olderVersions(_ run: Run, _ folder: String, _ series: Int, pins: String, minorPins: String) -> [String] {
        let lines = Names.glob(folder, "*").filter(realFolder).map(base).filter { !matches(versionFolder, in: $0).isEmpty }.map { name -> String in
            let version = name.hasPrefix("v") ? String(name.dropFirst()) : name
            let parts = version.components(separatedBy: ".")
            return "\(series == 1 ? parts[0] : parts[0] + "." + parts[1]) \(version) \(name)"
        }
        return olderOfEachLine(run, lines).filter { name in
            if Run.isSymlink(folder + "/" + name) { return false }
            let version = name.hasPrefix("v") ? String(name.dropFirst()) : name
            if pins.contains(" \(version) ") { return false }
            var minor = version
            if let dot = minor.lastIndex(of: ".") { minor = String(minor[..<dot]) }
            if minorPins.contains(" \(minor) ") {
                let pattern = "^" + (minor.range(of: ".").map { minor.replacingCharacters(in: $0, with: "\\.") } ?? minor) + "\\.[0-9]+$"
                let expression = try? NSRegularExpression(pattern: pattern)
                let installed = Names.glob(folder, "*").map { base($0) }.map { $0.hasPrefix("v") ? String($0.dropFirst()) : $0 }
                    .filter { name in expression.map { !matches($0, in: name).isEmpty } ?? false }
                guard let newest = sortedVersions(run, installed).last, newest != version else { return false }
            }
            // pyenv virtualenvs live inside
            if hasEntries(folder + "/" + name + "/envs") { return false }
            return true
        }.map { folder + "/" + $0 }
    }

    /// An unreadable envs folder may still contain virtual environments.
    static func hasEntries(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno != ENOENT }
        guard info.st_mode & S_IFMT == S_IFDIR else { return true }
        return (try? FileManager.default.contentsOfDirectory(atPath: path).isEmpty) != true
    }

    static func sortedVersions(_ run: Run, _ rows: [String], keys: [String] = ["-V"]) -> [String] {
        guard !rows.isEmpty else { return [] }
        let result = run.shell.timedCapture(run.log.stepSeconds, ["sort"] + keys, input: rows.joined(separator: "\n") + "\n")
        guard result.status == 0, result.data.last == 10 else { return [] }
        let sorted = Files.records(result.data).map { String(decoding: $0, as: UTF8.self) }
        return sorted.count == rows.count && Set(sorted) == Set(rows) ? sorted : []
    }

    static func olderOfEachLine(_ run: Run, _ rows: [String]) -> [String] {
        guard !rows.isEmpty else { return [] }
        var previous: String?, last = "", older: [String] = []
        for row in sortedVersions(run, rows, keys: ["-k1,1", "-k2,2V"]) {
            let first = Awk.field(row, 1)
            if first == previous { older.append(last) }
            previous = first
            last = Awk.field(row, 3)
        }
        return older
    }

    /// Playwright browsers no install of Playwright uses, old Puppeteer builds and Cypress versions (about 600 MB each).
    static func playwright(_ run: Run) {
        guard run.taskAllowed("clean.playwright") else { return }
        let caches = run.env.home + "/Library/Caches", cypress = caches + "/Cypress"
        run.candidates.cover(caches + "/ms-playwright")   // browsers in use stay
        run.candidates.cover(caches + "/ms-playwright-go")
        var found = (unusedPlaywrightBuilds(caches + "/ms-playwright") ?? []).map { $0 + "\n" }.joined()
        // Puppeteer keeps no list of who uses a build: the newest of each stays
        for folder in Names.glob(run.env.home + "/.cache/puppeteer", "*") where realFolder(folder) {
            let rows = Names.glob(folder, "*").filter(realFolder).map(base).compactMap { name -> String? in
                let string = name as NSString
                guard !name.contains(" "), !name.contains("\t"), let match = buildFolder.firstMatch(in: name, range: NSRange(location: 0, length: string.length)) else { return nil }
                return "\(string.substring(with: match.range(at: 1))) \(string.substring(with: match.range(at: 2))) \(name)"
            }
            found += prefixed(olderOfEachLine(run, rows), folder).joined(separator: "\n") + "\n"
        }
        run.candidates.cover(cypress)
        if realFolder(cypress) {
            let versions = Names.glob(cypress, "*").filter(realFolder).map(base).filter { !matches(plainVersion, in: $0).isEmpty }
            let sorted = Array(sortedVersions(run, versions).dropLast())
            found += prefixed(sorted, cypress).joined(separator: "\n") + "\n"
        }
        let builds = Bash.lines(found).filter { !$0.isEmpty }.joined(separator: "\n")
        guard !builds.isEmpty else { return }
        run.register(task: "clean.playwright", level: 2, label: format(run, "Unused Playwright browsers, old Puppeteer and Cypress builds (%s)", String(Run.count(builds))),
                     kb: run.kbl(builds), kind: .rm, paths: builds, keySource: itemsKey("browsers", builds))
    }

    /// Playwright's own rule (the registry's `_validateInstallationCache`): every install writes a link to its package into
    /// `.links`, and a build no live install's browsers.json names is unused. A link to a folder that is gone names nothing.
    /// nil when any install cannot be read, so nothing is offered: a project on a disk that is not connected, or in a folder
    /// macOS asks before opening, still uses its builds.
    static func unusedPlaywrightBuilds(_ registry: String) -> [String]? {
        let files = FileManager.default
        guard let links = try? files.contentsOfDirectory(atPath: registry + "/.links") else { return nil }
        var used: Set<String> = []
        for link in links {
            guard let data = files.contents(atPath: registry + "/.links/" + link) else { return nil }
            let package = String(decoding: data, as: UTF8.self)
            var info = stat()
            if stat(package, &info) != 0 {
                guard errno == ENOENT || errno == ENOTDIR else { return nil }
                let parts = package.split(separator: "/", omittingEmptySubsequences: false)
                if parts.count > 2, parts[1] == "Volumes", !Run.isDirectory("/Volumes/" + parts[2]) { return nil }
                continue
            }
            guard case .array(let browsers)? = JSONValue.parse(file: package + "/browsers.json")?["browsers"] else { return nil }
            for browser in browsers {
                guard let name = browser["name"]?.string, let revision = browser["revision"]?.string else { return nil }
                used.insert(name.replacingOccurrences(of: "-", with: "_") + "-" + revision)
            }
        }
        // Playwright's isBrowserDirectory: a revision override's <name>_<platform>_special-<revision> is never one.
        // shortcut: its allDownloadableDirectoriesThatEverExisted as of 1.62; a browser added later is never offered
        let kinds = ["android", "chromium", "firefox", "webkit", "ffmpeg", "firefox_beta", "chromium_tip_of_tree", "chromium_headless_shell",
                     "chromium_tip_of_tree_headless_shell", "winldd"]
        return ((try? files.contentsOfDirectory(atPath: registry)) ?? []).sorted().filter { name in
            kinds.contains { name.hasPrefix($0 + "-") } && !used.contains(name) && realFolder(registry + "/" + name)
        }.map { registry + "/" + $0 }
    }
}
