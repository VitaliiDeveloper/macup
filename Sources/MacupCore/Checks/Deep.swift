import Darwin
import Foundation

extension Checks {
    static func deep(_ run: Run, exclusions: ScanExclusions? = nil, beforeWalk: () -> Void = {}) {
        guard run.arguments.deep else { return }
        let out = run.out, home = deepPath(run.env.home).path ?? run.env.home
        let paths = Paths(home: home)
        out.beginSection("Deep scan")
        out.step("Measuring your home folder (can take a few minutes)")
        let exclusions = exclusions ?? (try! ScanExclusions(paths: []))
        let walker = StorageWalker(exclusions: exclusions, seconds: run.log.stepSeconds)
        func resolve(_ path: String) -> DeepRoot {
            Interrupt.check()
            return deepPath(path, exclusions: exclusions)
        }
        let configured = run.safePaths.configuredProjectRoots()
        let projects = configured.map(resolve)
        let unresolvedProject = projects.contains(where: \.uncertain)
        let roots = projects.compactMap(\.path).filter { root in
            !Env.namesRoot(root) && !Bash.starts(home + "/", root + "/")
        }
        let supportPath = home + "/Library/Application Support", downloadsPath = home + "/Downloads"
        let supportRoot = resolve(supportPath), downloadsRoot = resolve(downloadsPath)
        var largest = StorageGroup(group: "home", scope: home)
        var support = StorageGroup(group: "application_support", scope: supportRoot.path ?? supportPath)
        var old = StorageGroup(group: "old_downloads", scope: downloadsRoot.path ?? downloadsPath)
        var large = StorageGroup(group: "large_files", scope: old.scope)
        var artifacts = StorageGroup(group: "project_artifacts", scope: home)
        let cutoff = StorageItem.oldDownloadsCutoff(now: Int64(time(nil)))
        let downloadsPrefix = old.scope + "/"
        let supportPrefix = support.scope + "/"

        var counted = [String: [dev_t: Set<ino_t>]]()
        var report = StorageReport(scope: home)
        // A configured project path can be inside a package and must stay out of the summary.
        var unvisitedRoots = Set(roots)
        var scopes = [home]
        for root in roots.sorted(by: { $0.utf8.count < $1.utf8.count }) {
            if !scopes.contains(where: { Bash.starts(root + "/", $0 + "/") }) { scopes.append(root) }
        }
        func failed(_ path: String) {
            let prefix = path + "/"
            guard Bash.starts(prefix, home + "/") else {
                artifacts.incomplete = true
                return
            }
            largest.incomplete = true
            func overlaps(_ root: String) -> Bool {
                Bash.starts(prefix, root + "/") || Bash.starts(root + "/", prefix)
            }
            if supportRoot.uncertain || overlaps(support.scope) { support.incomplete = true }
            if downloadsRoot.uncertain || overlaps(old.scope) {
                old.incomplete = true
                large.incomplete = true
            }
            if unresolvedProject || path.utf8.elementsEqual(home.utf8) || roots.contains(where: overlaps) { artifacts.incomplete = true }
        }
        beforeWalk()
        for scope in scopes {
            let scanningHome = scope.utf8.elementsEqual(home.utf8)
            var artifactDepth: Int?
            _ = walker.walk(scope: scope, deep: true, skipped: { report.skipped.insert($0) }, failed: failed, directory: { path, depth in
                if scanningHome && depth == 0 { return .descend }
                if !unvisitedRoots.isEmpty { unvisitedRoots.remove(path) }
                if let artifactDepth, depth > artifactDepth { return .descend }
                artifactDepth = nil
                guard deepArtifact(path, roots: roots) else { return .descend }
                artifactDepth = depth
                // Large files inside a Downloads project still count, even below an artifact.
                return Bash.starts(path, downloadsPrefix) ? .descend : .measure
            }) { item, info, depth, links in
                let path = item.path
                let directory = info.st_mode & S_IFMT == S_IFDIR
                func measured(_ group: inout StorageGroup) -> StorageItem? {
                    guard !links.isEmpty else { return item }
                    var logical = directory ? item.logicalBytes : 0
                    var allocated = directory ? item.allocatedBytes : 0
                    for link in links {
                        guard counted[group.group, default: [:]][link.device, default: []].insert(link.inode).inserted else {
                            if !directory { return nil }
                            continue
                        }
                        guard logical <= Int64.max - link.logicalBytes, allocated <= Int64.max - link.allocatedBytes else {
                            group.incomplete = true
                            return nil
                        }
                        logical += link.logicalBytes
                        allocated += link.allocatedBytes
                    }
                    return StorageItem(path: path, logicalBytes: logical, allocatedBytes: allocated, modified: item.modified)
                }
                if directory, depth == artifactDepth {
                    if let entry = measured(&artifacts) { artifacts.include(entry, limit: 8) }
                    artifactDepth = nil
                }
                guard scanningHome else { return }
                if depth == 1, !SafePaths.lastName(path).hasPrefix(".."), let entry = measured(&largest) { largest.include(entry, limit: 12) }
                if depth == 3, Bash.starts(path, supportPrefix), !SafePaths.lastName(path).hasPrefix("."), let entry = measured(&support) {
                    support.include(entry, limit: 10)
                }
                guard Bash.starts(path, downloadsPrefix) else { return }
                if depth == 2, item.modified <= cutoff, let entry = measured(&old) {
                    old.appendMatch(entry)
                }
                if !directory, item.logicalBytes > 1_073_741_824, let entry = measured(&large) {
                    large.appendMatch(entry, limit: 10)
                }
            }
        }
        // A root can appear or change spelling before the walker first opens its parent.
        if resolve(supportPath) != supportRoot { failed(support.scope) }
        if resolve(downloadsPath) != downloadsRoot { failed(old.scope) }
        for (requested, initial) in zip(configured, projects) {
            let current = resolve(requested)
            if initial != current {
                artifacts.incomplete = true
                failed(initial.path ?? current.path ?? requested)
            }
        }
        report.groups = [largest, support, old, large, artifacts]
        report.incomplete = report.groups.contains(where: \.incomplete)
        run.storage = report

        func size(_ bytes: Int64) -> String { Size.hum(bytes / 1024 + (bytes % 1024 == 0 ? 0 : 1)) }
        func list(_ group: StorageGroup) {
            for item in group.items {
                let path = item.path.utf8.contains { $0 < 32 || $0 == 127 } ? String(item.path.debugDescription.dropFirst().dropLast()) : item.path
                let name = group.group == "application_support" ? SafePaths.lastName(path) : paths.tildify(path)
                out.sub("\(size(item.allocatedBytes))  \(name)")
            }
        }
        out.info("Largest folders in your home:")
        list(largest)
        out.info("Largest folders in Application Support (mostly app data, not caches):")
        list(support)
        if !old.items.isEmpty {
            out.info("Downloads older than 90 days: %s items, %s — review and delete what you don't need", String(old.items.count), size(old.allocatedBytes))
        }
        if !large.items.isEmpty {
            out.info("Files over 1 GB in Downloads:")
            list(large)
        }
        out.step("Scanning projects for build artifacts")
        if !artifacts.items.isEmpty {
            out.info("Project build artifacts (node_modules, Pods, .build, .dart_tool, .next, .venv, Rust and Maven target, Gradle build): %s total; largest:",
                     size(artifacts.allocatedBytes))
            list(artifacts)
            if !run.task("clean.stale_node_modules") {
                out.info("Tip: enable clean.stale_node_modules in the config to remove node_modules from projects you haven't touched in %s days",
                         String(run.settings.staleProjectDays))
            }
        } else if !artifacts.incomplete {
            let visible = roots.filter { !unvisitedRoots.contains($0) && !exclusions.excludes($0) }
            if visible.isEmpty { out.info("No project folders found. Set project_dirs in %s", run.env.paths.tildify(run.env.conf)) }
            else { out.info("No build artifacts in: %s", visible.map(paths.tildify).joined(separator: ", ")) }
        }
        for reason in StorageReport.Skip.allCases where report.skipped.contains(reason) { out.info(reason.rawValue) }
        if report.incomplete { out.err("Deep scan is incomplete. Some locations could not be measured.") }
    }

    private struct DeepRoot: Equatable {
        let path: String?
        var uncertain = false

        static func == (left: Self, right: Self) -> Bool {
            left.uncertain == right.uncertain && (left.path ?? "").utf8.elementsEqual((right.path ?? "").utf8)
        }
    }

    // macOS supplies temporary homes under these two aliases. Never resolve a link below them.
    private static func deepPath(_ path: String, exclusions: ScanExclusions? = nil) -> DeepRoot {
        let physical = path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
        guard physical.hasPrefix("/"), !physical.utf8.contains(0),
              !physical.utf8.split(separator: UInt8(ascii: "/")).contains(where: { $0.elementsEqual("..".utf8) }) else { return DeepRoot(path: physical) }
        if exclusions?.exclusion(of: physical) == true { return DeepRoot(path: nil) }
        let directory = open(physical, O_SEARCH | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        // A denied parent can hide the spelling on disk. Missing defaults and skipped links are normal.
        guard directory >= 0 else {
            if errno == ENOENT || errno == ENOTDIR { return DeepRoot(path: nil) }
            return DeepRoot(path: physical, uncertain: errno != ELOOP)
        }
        defer { close(directory) }
        // The default ~/work can name ~/Work on a case-insensitive volume.
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(directory, F_GETPATH, &buffer) == 0, let resolved = String(validatingUTF8: buffer) else {
            return DeepRoot(path: physical, uncertain: true)
        }
        return DeepRoot(path: resolved)
    }

    private static func deepArtifact(_ path: String, roots: [String]) -> Bool {
        let name = SafePaths.lastName(path)
        switch name {
        case "node_modules", "Pods", ".build", ".dart_tool", "DerivedData", ".next", ".venv", "target", "build": break
        default: return false
        }
        guard roots.contains(where: { root in
            path.utf8.elementsEqual(root.utf8) || (Bash.starts(path, root + "/") && path.utf8.dropFirst(root.utf8.count).filter { $0 == UInt8(ascii: "/") }.count <= 6)
        }) else { return false }
        guard name == "target" || name == "build" else { return true }
        let parent = open(Measure.parent(path), O_SEARCH | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard parent >= 0 else { return false }
        defer { close(parent) }
        let markers = name == "target" ? ["Cargo.toml", "pom.xml"] : ["build.gradle", "build.gradle.kts"]
        return markers.contains { marker in
            var info = stat()
            return fstatat(parent, marker, &info, AT_SYMLINK_NOFOLLOW) == 0 && info.st_mode & S_IFMT == S_IFREG
        }
    }

    /// `… | sort -rn`, through the real sort: equal sizes come out in the order the locale gives, as in 2.9.
    static func sortedBySize(_ run: Run, _ text: String) -> [String] {
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { return [] }
        _ = fcntl(ends[1], F_SETNOSIGPIPE, 1)   // a sort that is gone makes the write fail, not macup die
        let writer = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        // from another thread: sort reads everything before it writes, and a pipe holds only so much
        Thread { try? writer.write(contentsOf: Data(text.utf8)); try? writer.close() }.start()
        let sorted = run.shell.capture(["sort", "-rn"], stdin: .fd(ends[0])).output
        close(ends[0])
        return records(sorted)
    }
}

extension StorageItem {
    // BSD find -mtime +90 counts complete days.
    static func oldDownloadsCutoff(now: Int64) -> Int64 { now - 91 * 86400 }
}

private extension StorageGroup {
    mutating func appendMatch(_ item: StorageItem, limit: Int = .max) {
        guard logicalBytes <= Int64.max - item.logicalBytes, allocatedBytes <= Int64.max - item.allocatedBytes else {
            incomplete = true
            return
        }
        logicalBytes += item.logicalBytes
        allocatedBytes += item.allocatedBytes
        if items.count < limit { items.append(item) }
        else { truncated = true }
    }
}
