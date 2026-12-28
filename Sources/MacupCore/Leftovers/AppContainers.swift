import Foundation

/// Containers of apps that are gone, with no setting: interactive and pick-only, like dev containers. Spotlight does not index
/// what is inside an app, and an extension or XPC service can have an id of its own (Telegram's calls helper is
/// org.telegram.calls.RemoteVideo), so the ids of every bundle inside the apps in the app folders count too.
extension Leftovers {
    static let appContainersTask = "clean.app_containers"

    /// After the leftovers of deleted apps: a container clean.orphan_data offers goes with the rest of that app's data.
    static func registerAppContainers(_ run: Run) {
        let state = state(run)
        // only a check lists them and only a pick takes them: a clean would look for nothing it can use
        guard run.taskAllowed(appContainersTask), state.interactive, run.arguments.dry || !run.arguments.pick.isEmpty else { return }
        let out = run.out
        out.step("Looking for containers of apps that are gone")
        let taken = Set(Bash.lines(state.allow))
        var gone = Names.glob(run.env.home + "/Library/Containers", "*").filter { appContainer(run, $0) && !taken.contains($0) }
        guard !gone.isEmpty else { return }
        guard var ids = spotlightIDs(run) else {
            out.info("App containers: Spotlight does not answer, so macup cannot tell which apps are gone; nothing offered")
            return
        }
        gone = gone.filter { !owned(basename($0), ids) }
        guard !gone.isEmpty else { return }
        guard let bundled = bundledIDs(run, state) else {
            out.info("App containers: an app folder could not be read, so macup cannot tell which apps are gone; nothing offered")
            return
        }
        ids.formUnion(bundled)
        gone = gone.filter { !owned(basename($0), ids) }
        guard !gone.isEmpty else { return }
        // on macOS 15 a check hung on the attributes of a protected container's Data alone, waiting for macOS to ask
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 || fullDiskAccess(run) else {
            // a container's own folder holds no app data: listing it asks nothing
            let left = gone.filter { (try? FileManager.default.contentsOfDirectory(atPath: $0))?.contains { $0 != containerMarker } ?? true }
            if !left.isEmpty { out.info(beforeTahoe, String(left.count)) }
            return
        }
        let files = Cleanup.openFiles(run.shell)
        // one line for all: without Full Disk Access every run would say each again
        let unread = gone.filter {
            !offerContainer(run, $0, files, task: appContainersTask, label: "Container of an app that is gone: %s (changed %s)", key: "appc:")
        }
        if !unread.isEmpty { out.info(unreadable, unread.map(basename).joined(separator: ", ")) }
    }

    static let beforeTahoe = "App containers: %s may be left by apps that are gone; to list them, give your terminal Full Disk Access (System Settings → Privacy & Security): before macOS 26, looking into them can make macOS ask about other apps' data"

    static func appContainer(_ run: Run, _ path: String) -> Bool {
        containerName(run, path) != nil && Run.isDirectory(path) && !Run.isSymlink(path) && !devContainer(run, path)
    }

    /// The bundle ids of the apps Spotlight knows, anywhere (Xcode builds in DerivedData too), lowercased; nil when Spotlight
    /// does not know Finder.
    static func spotlightIDs(_ run: Run) -> Set<String>? {
        let output = run.shell.capture(["mdfind", "-attr", "kMDItemCFBundleIdentifier", "kMDItemContentType == 'com.apple.application-bundle'"]).output
        let ids = Set(Bash.lines(output).compactMap { line -> String? in
            guard let field = line.range(of: "kMDItemCFBundleIdentifier = ", options: .backwards) else { return nil }
            let id = lc(String(line[field.upperBound...]))
            return id.isEmpty || id == "(null)" ? nil : id
        })
        return ids.contains("com.apple.finder") ? ids : nil
    }

    /// The bundle ids of the apps in the app folders and of every app, extension, XPC service and helper inside them,
    /// lowercased; nil when a folder could not be read. Apple's apps hold Apple's ids only, never offered anyway, and resource
    /// bundles run nothing of their own: walking Xcode, Final Cut Pro and their bundles took 11 of 12 seconds.
    static func bundledIDs(_ run: Run, _ state: State) -> Set<String>? {
        scanApps(run, state)
        guard !state.appsUnknown else { return nil }
        var ids = Set(state.apps.map(\.id))
        let roots = state.apps.filter { !Bash.starts($0.id, "com.apple.") }.map(\.path)
        guard !roots.isEmpty else { return ids }
        // -H: an app linked into an app folder is looked into where it is
        let found = Files.find(run, ["-H"] + roots + ["(", "-name", "*.bundle", "-o", "-name", "*.lproj", ")", "-prune", "-o",
                                       "(", "-path", "*/Contents/Info.plist", "-o", "-path", "*.appex/Info.plist", "-o", "-path", "*.xpc/Info.plist",
                                       "-o", "-path", "*.app/Info.plist", ")"])
        guard found.status == 0 else { return nil }
        for file in found.lines {
            if let id = raw(plist(file), "CFBundleIdentifier"), !id.isEmpty { ids.insert(lc(id)) }
        }
        return ids
    }

    /// A container has an app while its id or a parent id (see appFor) is installed; a Team ID in front
    /// (S8EX82NJP6.com.macpaw.CleanMyMac-mas.HealthMonitor) is no part of the app's id.
    static func ownerIDs(_ name: String) -> [String] {
        var names = [name]
        let parts = name.split(separator: ".", maxSplits: 1)
        if parts.count == 2, parts[0].count == 10, parts[0].unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) || ("0"..."9").contains($0) }) {
            names.append(String(parts[1]))
        }
        return names.flatMap { parents(lc($0)) }
    }

    static func owned(_ name: String, _ ids: Set<String>) -> Bool {
        ownerIDs(name).contains(where: ids.contains)
    }

    /// Judged again once, before the first picked container moves; nil when macup cannot tell.
    static func appInstalled(_ run: Run, _ name: String) -> Bool? {
        let state = state(run)
        if !state.containersRechecked {
            state.containersRechecked = true
            if let spotlight = spotlightIDs(run), let bundled = bundledIDs(run, state) { state.containerIDs = spotlight.union(bundled) }
        }
        return state.containerIDs.map { owned(name, $0) }
    }
}
