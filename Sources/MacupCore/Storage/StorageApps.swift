import Darwin
import Foundation

struct StorageApps {
    let shell: Shell
    private var env: Env { shell.env }
    private var library: String { env.home + "/Library" }
    private var roots: [String] { env.apps.split(separator: ":").map(String.init) }
    private typealias Failure = ReviewedTrash.Failure
    private typealias Refusal = AppInventory.Refusal

    func review(app: String, related: [String] = []) throws -> [ReviewedTrash.Selection] {
        let paths = related + [app]
        guard ReviewedTrash.Directory.valid(app), roots.contains(where: { Bash.starts(app, $0 + "/") }),
              Bash.ends(app, ".app") else { throw Refusal.unverified }
        guard related.count <= 2, related.allSatisfy(ReviewedTrash.Directory.valid), Set(paths).count == paths.count,
              related.allSatisfy({ [library + "/Caches", library + "/Preferences"].contains(Measure.parent($0)) })
        else { throw Refusal.related }
        let service = ReviewedTrash(env: env)
        return try paths.map { path in
            try service.reviewApp(scope: Measure.parent(path), path: path, app: app, validate: validate)
        }
    }

    func validate(_ item: ReviewedTrash.AppItem) throws -> String {
        let movingApp = Leftovers.same(item.app, item.originalPath)
        let owner = movingApp ? item.currentPath : item.app
        guard Leftovers.same(item.scope, Measure.parent(item.originalPath)) else { throw Refusal.unverified }
        let report = inventory(moving: item)
        if let issue = report.issue { throw issue }
        guard !report.incomplete else { throw Refusal.incomplete }
        guard let app = report.apps.first(where: { Leftovers.same($0.path, item.app) }) else { throw Refusal.unverified }
        if let path = app.unverifiedPath { throw AppInventory.UnverifiedPath(path: path) }
        if let refusal = app.refusal { throw refusal }
        guard movingApp || app.related.contains(where: { $0.selectable && Leftovers.same($0.path, item.originalPath) })
        else { throw Refusal.related }
        guard let files = try? AppFiles(device: ReviewedTrash.Directory(env.home).info.st_dev),
              let commands = try? processes() else { throw Refusal.incomplete }
        guard !running(app, at: owner, processes: commands) else { throw Refusal.running }
        if let path = runningLink(report, processes: commands) { throw AppInventory.UnverifiedPath(path: path, reason: .runningLink) }
        guard var evidence = try? files.evidence(owner, moving: movingApp, bundle: true) else { throw Refusal.unverified }
        if !movingApp {
            guard let related = try? files.evidence(item.currentPath, moving: true, bundle: false) else { throw Refusal.related }
            evidence += related
        }
        return app.bundleID + ":" + evidence
    }

    private func processes() throws -> Set<String> {
        guard let answer = shell.capture(["ps", "-Aww", "-o", "comm="], seconds: 10), answer.status == 0,
              answer.output.contains("/"), !answer.output.contains("\u{fffd}") else { throw Failure.unavailable }
        var names = Set<String>()
        for line in Bash.lines(answer.output.lowercased()) where !line.isEmpty {
            let command = line.trimmingCharacters(in: .whitespaces)
            names.insert(Leftovers.basename(command))
            var ancestor = PythonPath.normpath(command)
            // normpath preserves a double leading slash, but macOS treats it as the same root.
            if Bash.starts(ancestor, "//") { ancestor.removeFirst() }
            while ancestor.hasPrefix("/"), ancestor != "/" {
                names.insert(ancestor)
                ancestor = Measure.parent(ancestor)
            }
            for name in command.split(separator: "/") where name.hasSuffix(".app") { names.insert(String(name)) }
        }
        return names
    }

    private func running(_ app: AppInventory.App, at currentPath: String, processes: Set<String>) -> Bool {
        processes.contains(Leftovers.basename(app.path).lowercased()) ||
            processes.contains(Leftovers.basename(currentPath).lowercased()) ||
            processes.contains(app.executable.lowercased())
    }

    private func runningLink(_ report: AppInventory, processes: Set<String>) -> String? {
        report.skippedLinkedFolders.first { path in
            let lower = path.lowercased()
            return lower.hasSuffix(".app") && processes.contains(lower)
        }
    }

    func inventory() -> AppInventory {
        var report = inventory(moving: nil)
        if let path = report.apps.lazy.compactMap(\.unverifiedPath).first { report.markIncomplete(at: path) }
        return report
    }

    private func inventory(moving item: ReviewedTrash.AppItem?) -> AppInventory {
        var report = AppInventory()
        var linkedApps = Set<String>()
        do {
            let home = try ReviewedTrash.Directory(env.home)
            var volume = statfs()
            guard fstatfs(home.descriptor, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw Failure.unsupported }
            let files = AppFiles(device: home.info.st_dev)
            let bundleOnly = item.map { Leftovers.same($0.app, $0.originalPath) } ?? false
            let moved = item.flatMap { Leftovers.same($0.originalPath, $0.currentPath) ? nil : $0 }
            let movedApp = moved.flatMap { Leftovers.same($0.originalPath, $0.app) ? $0 : nil }
            var paths = Set<String>()
            var scannedRoots = [String]()
            func collect(_ folder: String, depth: Int) {
                let parent: ReviewedTrash.Directory
                do { parent = try files.directory(folder) }
                catch Failure.unavailable where folder == env.home + "/Applications" && depth == 1 && errno == ENOENT { return }
                catch { report.markIncomplete(at: folder); return }
                guard let names = try? files.names(parent) else { report.markIncomplete(at: folder); return }
                if depth == 1 { scannedRoots.append(folder) }
                for name in names {
                    let path = folder + "/" + name
                    if let movedApp, Leftovers.same(path, Measure.parent(movedApp.currentPath)) { continue }
                    guard let entry = try? files.stamp(parent, name) else { report.markIncomplete(at: path); continue }
                    if name.lowercased().hasSuffix(".app") {
                        if entry.mode & S_IFMT == S_IFLNK {
                            linkedApps.insert(path)
                            continue
                        }
                        guard entry.mode & S_IFMT == S_IFDIR else { report.markIncomplete(at: path); continue }
                        paths.insert(path)
                    } else if !bundleOnly && entry.mode & S_IFMT == S_IFLNK {
                        if !AppFiles.linksToFile(parent.descriptor, name) { report.markIncomplete(at: path) }
                    } else if depth < 3 && entry.mode & S_IFMT == S_IFDIR {
                        collect(path, depth: depth + 1)
                    }
                }
            }
            for root in roots { collect(root, depth: 1) }
            if let movedApp { paths.insert(movedApp.app) }
            report.skippedLinkedFolders = linkedApps.sorted(by: Names.codePointOrder)
            let commands = try? processes()
            if roots.isEmpty { report.markIncomplete(reason: .noRoots) }
            if commands == nil { report.markIncomplete(reason: .processesUnavailable) }
            if let commands, let path = runningLink(report, processes: commands) { report.markIncomplete(at: path, reason: .runningLink) }
            for path in paths.sorted(by: Names.codePointOrder) {
                let current = movedApp.flatMap { Leftovers.same($0.app, path) ? $0.currentPath : nil } ?? path
                do {
                    var app = try bundle(path, current: current, files: files)
                    app.running = commands.map { running(app, at: current, processes: $0) }
                    report.apps.append(app)
                } catch {
                    report.markIncomplete(error, at: current)
                    report.apps.append(.init(path: path, bundleID: "", vendor: "", protected: true))
                }
            }
            try services(&report, files: files, movedApp: movedApp)
            var otherIDs: Set<String>?
            if !report.incomplete && linkedApps.isEmpty && !bundleOnly && report.apps.contains(where: \.reviewable) {
                do {
                    otherIDs = try files.otherClientIDs(in: scannedRoots, listed: paths, processes: commands ?? [])
                } catch { report.markIncomplete(error) }
            }
            try data(&report, files: files, moved: moved, owner: item?.app, otherIDs: otherIDs)
        } catch { report.markIncomplete(error, at: env.home) }
        if report.incomplete {
            for index in report.apps.indices {
                for entry in report.apps[index].related.indices { report.apps[index].related[entry].selectable = false }
            }
        }
        return report
    }

    private func bundle(_ path: String, current: String, files: AppFiles) throws -> AppInventory.App {
        let root = try files.directory(current)
        let contents = current + "/Contents"
        let metadata = contents + "/Info.plist"
        let info = try files.plist(metadata)
        guard let identifier = info["CFBundleIdentifier"] as? String, identifier.utf8.count <= NAME_MAX,
              Leftovers.isLabel(identifier) else { throw AppInventory.UnverifiedPath(path: metadata) }
        let vendor = Leftovers.vendorOf(identifier)
        let executable = info["CFBundleExecutable"] as? String ?? ""
        let supported = getuid() != 0 && !vendor.isEmpty && vendor != "com.apple" && vendor != Leftovers.lc(identifier)
            && !identifier.contains("..") && !identifier.hasSuffix(".") && info["CFBundlePackageType"] as? String == "APPL"
            && !executable.isEmpty && !executable.contains("/") && executable != "." && executable != ".." && SafePaths.singleLine(executable)
            && Bash.ends(path, ".app") && !path.hasPrefix("/System/") && !path.contains("/.Trash/")
            && !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        var app = AppInventory.App(path: path, bundleID: identifier, vendor: vendor, protected: !supported || AppFiles.protected(.init(root.info)))
        app.executable = executable
        if !app.protected {
            let program = try files.stamp(contents + "/MacOS/" + executable)
            app.protected = program.mode & S_IFMT != S_IFREG || program.mode & 0o111 == 0 || AppFiles.protected(program)
        }
        if info["SMPrivilegedExecutables"] != nil { app.privilegedServices.append(path + "/Contents/Info.plist") }
        if Leftovers.basename(path).lowercased().contains("uninstall") { app.uninstallers.append(path) }
        for subfolder in ["", "/Contents", "/Contents/MacOS", "/Contents/Resources", "/Contents/Library"] {
            for name in try files.optionalNames(current + subfolder) {
                let child = path + subfolder + "/" + name
                if name.lowercased().contains("uninstall") { app.uninstallers.append(child) }
                if name == "_MASReceipt" { app.protected = true }
                if subfolder == "/Contents/Library" && ["LaunchDaemons", "LaunchServices", "SystemExtensions"].contains(name) {
                    app.privilegedServices.append(child)
                }
            }
        }
        return app
    }

    private func services(_ report: inout AppInventory, files: AppFiles, movedApp: ReviewedTrash.AppItem?) throws {
        let bundles = report.apps.map { app in
            var paths = [app.path.lowercased()]
            if let movedApp, movedApp.app == app.path { paths.append(movedApp.currentPath.lowercased()) }
            return paths
        }
        for folder in ["LaunchDaemons", "PrivilegedHelperTools"] {
            let directory = env.sysLib + "/" + folder
            for name in try files.optionalNames(directory) {
                let path = directory + "/" + name
                var ids = [Leftovers.plistName(path)]
                var programs = Set<String>()
                if folder == "LaunchDaemons" && name.lowercased().hasSuffix(".plist") {
                    let info = try files.plist(path)
                    ids += Leftovers.associatedIDs(info) + [Leftovers.raw(info, "Label") ?? ""]
                    guard info["Program"] == nil || info["Program"] is String,
                          info["ProgramArguments"] == nil || info["ProgramArguments"] is [String] else { throw AppInventory.UnverifiedPath(path: path) }
                    var arguments = info["ProgramArguments"] as? [String] ?? []
                    if let program = info["Program"] as? String { arguments.append(program) }
                    for argument in arguments where argument.hasPrefix("/") {
                        guard !argument.utf8.contains(0) else { throw AppInventory.UnverifiedPath(path: path) }
                        programs.insert(PythonPath.normpath(argument).lowercased())
                        programs.insert(PythonPath.realpath(argument).lowercased())
                    }
                }
                let vendors = Set(ids.map(Leftovers.vendorOf).filter { !$0.isEmpty })
                func references(_ bundle: String) -> Bool {
                    programs.contains { $0 == bundle || $0.hasPrefix(bundle + "/") }
                }
                for index in report.apps.indices {
                    let app = report.apps[index]
                    if vendors.contains(app.vendor) || bundles[index].contains(where: references) {
                        report.apps[index].privilegedServices.append(path)
                    }
                }
            }
        }
        let uninstallers = report.apps.filter { $0.uninstallers.contains($0.path) }
        var support = [String: [String]]()
        for base in [library, env.sysLib] {
            let directory = base + "/Application Support"
            for name in try files.optionalNames(directory) {
                support[Leftovers.lc(name), default: []].append(directory + "/" + name)
            }
        }
        for index in report.apps.indices {
            let app = report.apps[index]
            guard !app.vendor.isEmpty, app.vendor != "com.apple" else { continue }
            for other in uninstallers where other.path != app.path && other.vendor == app.vendor {
                report.apps[index].uninstallers.append(other.path)
            }
            let title = Leftovers.lc(String(Leftovers.basename(app.path).dropLast(4)))
            let names = Set([title, Leftovers.lastComponent(app.vendor), app.vendor, Leftovers.lc(app.bundleID)])
            for path in names.flatMap({ support[$0] ?? [] }).sorted(by: Names.codePointOrder) {
                do {
                    guard try files.stamp(path).mode & S_IFMT == S_IFDIR else { continue }
                    for name in try files.names(files.directory(path)) where name.lowercased().contains("uninstall") {
                        report.apps[index].uninstallers.append(path + "/" + name)
                    }
                } catch {
                    // Only the apps this folder may belong to depend on its contents.
                    report.apps[index].unverifiedPath = report.apps[index].unverifiedPath ?? path
                }
            }
        }
    }

    private func data(_ report: inout AppInventory, files: AppFiles, moved: ReviewedTrash.AppItem?, owner: String?, otherIDs: Set<String>?) throws {
        let folders = ["Application Support", "Caches", "Containers", "Group Containers", "HTTPStorages", "Logs", "Preferences", "Saved Application State", "WebKit"]
        var entries = [(folder: String, name: String, lower: String)]()
        let parent = try? files.directory(library)
        for folder in folders {
            let directory = library + "/" + folder
            if !["Application Support", "Caches", "Preferences"].contains(folder),
               let entry = parent?.stamp(folder), entry.mode & S_IFMT == S_IFLNK {
                report.skippedLinkedFolders.append(directory)
                continue
            }
            var names = try files.optionalNames(directory)
            if let moved, Leftovers.same(Measure.parent(moved.originalPath), directory) { names.append(Leftovers.basename(moved.originalPath)) }
            entries += names.map { (folder, $0, Leftovers.lc($0)) }
        }
        let clients = report.apps.map(\.bundleID) + (otherIDs ?? [])
        let installed = Set(clients.map(Leftovers.lc))
        var claims = [String: Int]()
        for client in clients {
            for domain in Leftovers.ownerIDs(client) { claims[domain, default: 0] += 1 }
        }
        for index in report.apps.indices {
            Interrupt.check()
            let app = report.apps[index], vendor = app.vendor, identifier = Leftovers.lc(app.bundleID)
            if let owner, !Leftovers.same(owner, app.path) { continue }
            guard !vendor.isEmpty else { continue }
            let shared = identifier.hasPrefix("group.") || ["shared", "common", "group"].contains(Leftovers.lastComponent(identifier))
            // Only a completed ownership scan can rule out other clients, including skipped apps.
            let unique = otherIDs != nil && !shared && app.reviewable && claims[identifier] == 1
                && !Leftovers.ownerIDs(app.bundleID).dropFirst().contains(where: installed.contains)
            let short = Leftovers.lastComponent(vendor)
            let title = Leftovers.lc(String(Leftovers.basename(app.path).dropLast(4)))
            for (folder, name, lower) in entries {
                let kind: AppInventory.Related.Kind
                if folder == "Group Containers" {
                    guard Leftovers.owned(name, [vendor]) || lower == "group." + vendor || lower.hasPrefix("group." + vendor + ".") else { continue }
                    kind = .shared
                } else if lower == identifier || lower == identifier + ".plist" || lower == identifier + ".savedstate" {
                    kind = .data
                } else if vendor != "com.apple" && (lower == vendor || lower.hasPrefix(vendor + ".") || (folder == "Application Support" && [short, title].contains(lower))) {
                    let domain = lower.hasSuffix(".plist") ? String(lower.dropLast(6)) : lower
                    if installed.contains(domain) { continue }
                    kind = .vendor
                } else { continue }
                let path = library + "/" + folder + "/" + name
                var selectable = false
                let cache = folder == "Caches" && name == app.bundleID
                let preference = folder == "Preferences" && name == app.bundleID + ".plist"
                if unique && (cache || preference) {
                    let current = moved.flatMap { Leftovers.same($0.originalPath, path) ? $0.currentPath : nil } ?? path
                    let entry = try files.stamp(current)
                    let expectedType = cache ? entry.mode & S_IFMT == S_IFDIR : entry.mode & S_IFMT == S_IFREG && entry.links == 1
                    selectable = !AppFiles.protected(entry) && expectedType
                }
                report.apps[index].related.append(.init(path: path, kind: kind, selectable: selectable))
            }
        }
    }
}
