import Darwin
import Foundation

extension Checks {
    static func deep(_ run: Run, exclusions: ScanExclusions? = nil) {
        guard run.arguments.deep else { return }
        let out = run.out, home = deepPath(run.env.home)
        let paths = Paths(home: home)
        out.beginSection("Deep scan")
        out.step("Measuring your home folder (can take a few minutes)")
        let exclusions = exclusions ?? (try! ScanExclusions(paths: []))
        let walker = StorageWalker(exclusions: exclusions, seconds: run.log.stepSeconds)
        let roots = run.safePaths.projectRoots().map(deepPath).filter { root in
            !Env.namesRoot(root) && !Bash.starts(home + "/", root + "/") && !exclusions.excludes(root)
        }
        var largest = StorageGroup(group: "home", scope: home)
        var support = StorageGroup(group: "application_support", scope: home + "/Library/Application Support")
        var old = StorageGroup(group: "old_downloads", scope: home + "/Downloads")
        var large = StorageGroup(group: "large_files", scope: old.scope)
        var artifacts = StorageGroup(group: "project_artifacts", scope: home)
        let cutoff = Int64(time(nil)) - 90 * 86400
        let downloadsPrefix = old.scope + "/"
        let supportPrefix = support.scope + "/"

        var scopes = [home]
        for root in roots.sorted(by: { $0.utf8.count < $1.utf8.count }) {
            if !scopes.contains(where: { root == $0 || Bash.starts(root, $0 + "/") }) { scopes.append(root) }
        }
        for scope in scopes {
            let scanningHome = scope == home
            var artifactDepth: Int?
            let status = walker.walk(scope: scope, directory: { path, depth in
                if let artifactDepth, depth > artifactDepth { return .descend }
                artifactDepth = nil
                guard deepArtifact(path, roots: roots) else { return .descend }
                artifactDepth = depth
                // Large files inside a Downloads project still count, even below an artifact.
                return Bash.starts(path, downloadsPrefix) ? .descend : .measure
            }) { item, info, depth in
                let path = item.path
                if info.st_mode & S_IFMT == S_IFDIR, depth == artifactDepth {
                    artifacts.include(item, limit: 8)
                    artifactDepth = nil
                }
                guard scanningHome else { return }
                if depth == 1, !SafePaths.lastName(path).hasPrefix("..") { largest.include(item, limit: 12) }
                if depth == 3, Bash.starts(path, supportPrefix), !SafePaths.lastName(path).hasPrefix(".") {
                    support.include(item, limit: 10)
                }
                guard Bash.starts(path, downloadsPrefix) else { return }
                if depth == 2, item.modified < cutoff {
                    old.appendMatch(item)
                }
                if info.st_mode & S_IFMT == S_IFREG, item.logicalBytes > 1_073_741_824 {
                    large.appendMatch(item, limit: 10)
                }
            }
            if status.incomplete {
                artifacts.incomplete = true
                if scanningHome {
                    largest.incomplete = true
                    support.incomplete = true
                    old.incomplete = true
                    large.incomplete = true
                }
            }
        }
        let groups = [largest, support, old, large, artifacts]
        let incomplete = groups.contains(where: \.incomplete)
        run.storage = StorageReport(scope: home, incomplete: incomplete, groups: groups)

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
            if roots.isEmpty { out.info("No project folders found. Set project_dirs in %s", run.env.paths.tildify(run.env.conf)) }
            else { out.info("No build artifacts in: %s", roots.map(paths.tildify).joined(separator: ", ")) }
        }
        if incomplete { out.err("Deep scan is incomplete. Some locations could not be measured.") }
    }

    // macOS supplies temporary homes under these two aliases. Never resolve a link below them.
    private static func deepPath(_ path: String) -> String {
        let physical = path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
        guard physical.hasPrefix("/"), !physical.utf8.contains(0),
              !physical.utf8.split(separator: UInt8(ascii: "/")).contains(where: { $0.elementsEqual("..".utf8) }) else { return physical }
        let directory = open(physical, O_SEARCH | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard directory >= 0 else { return physical }
        defer { close(directory) }
        // The default ~/work can name ~/Work on a case-insensitive volume.
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(directory, F_GETPATH, &buffer) == 0 else { return physical }
        return String(validatingUTF8: buffer) ?? physical
    }

    private static func deepArtifact(_ path: String, roots: [String]) -> Bool {
        let name = SafePaths.lastName(path)
        switch name {
        case "node_modules", "Pods", ".build", ".dart_tool", "DerivedData", ".next", ".venv", "target", "build": break
        default: return false
        }
        guard roots.contains(where: { root in
            path == root || (Bash.starts(path, root + "/") && path.utf8.dropFirst(root.utf8.count).filter { $0 == UInt8(ascii: "/") }.count <= 6)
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
