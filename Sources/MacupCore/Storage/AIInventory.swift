import Darwin

struct AIStorageInventory {
    enum Tool: String, CaseIterable {
        case codex, claudeCode = "claude_code", claudeDesktop = "claude_desktop"

        var title: String {
            switch self {
            case .codex: return "Codex"
            case .claudeCode: return "Claude Code"
            case .claudeDesktop: return "Claude Desktop"
            }
        }

        var categories: [Category] {
            switch self {
            case .codex: return [.sessions, .archives, .visualizations, .images, .databases, .caches, .other]
            case .claudeCode:
                return [.projectTranscripts, .subagents, .fileHistory, .sessions, .debug, .plugins, .caches, .shellSnapshots, .memory, .other]
            case .claudeDesktop: return [.virtualMachine, .sessionRecords, .caches, .other]
            }
        }
    }

    enum Category: String {
        case sessions, archives, visualizations, images, databases, caches, other
        case projectTranscripts = "project_transcripts", subagents = "subagent_transcripts", fileHistory = "file_history"
        case debug, plugins, shellSnapshots = "shell_snapshots", memory
        case virtualMachine = "virtual_machine", sessionRecords = "session_records"

        var title: String {
            switch self {
            case .sessions: return "Sessions"
            case .archives: return "Archived sessions"
            case .visualizations: return "Visualizations"
            case .images: return "Generated images"
            case .databases: return "Databases and sidecars"
            case .caches: return "Caches"
            case .other: return "Other data"
            case .projectTranscripts: return "Project transcripts"
            case .subagents: return "Subagent transcripts and related files"
            case .fileHistory: return "Edit backups"
            case .debug: return "Debug logs"
            case .plugins: return "Plugins and plugin caches"
            case .shellSnapshots: return "Shell snapshots"
            case .memory: return "Project memory"
            case .virtualMachine: return "Cowork virtual machine"
            case .sessionRecords: return "Desktop session records"
            }
        }

        var review: Review {
            switch self {
            case .sessions, .archives, .projectTranscripts, .subagents, .fileHistory, .sessionRecords: return .sessionData
            case .visualizations, .images: return .generatedContent
            case .databases: return .databaseState
            case .caches: return .applicationCache
            case .other: return .unclassified
            case .debug, .plugins, .shellSnapshots: return .toolData
            case .memory: return .memory
            case .virtualMachine: return .virtualMachine
            }
        }
    }

    enum Review: String {
        case sessionData = "session_data", generatedContent = "generated_content", databaseState = "database_state"
        case applicationCache = "application_cache", unclassified, toolData = "tool_data", memory, virtualMachine = "virtual_machine"

        var title: String {
            switch self {
            case .sessionData: return "May be needed to resume a session or restore edits."
            case .generatedContent: return "May contain generated work worth keeping."
            case .databaseState: return "May hold session or application state."
            case .applicationCache: return "Review in the owning app. Activity is unknown."
            case .unclassified: return "Purpose is unknown. Leave in place."
            case .toolData: return "Review in the owning tool before making changes."
            case .memory: return "May inform future sessions. Keep project memory."
            case .virtualMachine: return "Cowork uses this virtual machine to run tasks."
            }
        }
    }

    enum Ranking: String, CaseIterable {
        case codexSessions = "codex_sessions", visualizationIDs = "visualization_ids", claudeProjects = "claude_projects"
        case desktopRecords = "desktop_records"

        var title: String {
            switch self {
            case .codexSessions: return "Largest identified Codex session files"
            case .visualizationIDs: return "Largest Codex visualization IDs"
            case .claudeProjects: return "Largest Claude Code project storage folders"
            case .desktopRecords: return "Largest identified Claude Desktop session records"
            }
        }
    }

    struct Report {
        let tool: Tool
        var roots: [(path: String, status: StorageWalker.Status, knownHost: String?)] = []
        var skipped = Set<StorageReport.Skip>()
        var totals = [Category: StorageGroup]()
        var rankings = [Ranking: StorageGroup]()

        var incomplete: Bool {
            roots.contains { $0.status.incomplete } || totals.values.contains(where: \.incomplete)
        }
    }

    static func scan(home: String, exclusions: ScanExclusions, owner: uid_t = geteuid()) -> [Report] {
        let homeParts = home.utf8.split(separator: UInt8(ascii: "/"))
        let home = "/" + homeParts.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "/")
        let support = home + "/Library/Application Support/"
        let desktop = AppRecords.folder(home)
        let vm = support + "Claude/vm_bundles"
        var hardLinks = Set<ReviewedTrash.Identity>()
        var walker = StorageWalker(exclusions: exclusions)
        walker.inventory = .init(homeDepth: homeParts.count, owner: owner, countHardLink: {
            hardLinks.insert(ReviewedTrash.Identity($0)).inserted
        }, includePackage: { $0 == vm || Bash.starts($0, vm + "/") })

        return Tool.allCases.map { tool in
            var report = Report(tool: tool)
            let roots: [(path: String, fixed: Category?, knownHost: String?)]
            switch tool {
            case .codex:
                roots = [(home + "/.codex", nil, nil), (home + "/.cache/codex-runtimes", .caches, nil),
                         (support + "Codex", nil, "ChatGPT.app")]
            case .claudeCode: roots = [(home + "/.claude", nil, nil)]
            case .claudeDesktop: roots = [(Measure.parent(desktop), nil, nil)]
            }
            for (root, fixed, knownHost) in roots {
                let appSupport = Bash.starts(root, support)
                let status = walker.walk(scope: root, skipped: { report.skipped.insert($0) }) { item, info, _ in
                    let parts = item.path.utf8.dropFirst(root.utf8.count).split(separator: UInt8(ascii: "/"))
                        .map { String(decoding: $0, as: UTF8.self) }
                    let directory = info.st_mode & S_IFMT == S_IFDIR
                    let category = fixed ?? Self.category(tool, parts: parts, directory: directory, appSupport: appSupport)
                    // Walker folder totals serve the ranking. Each entry's own bytes contribute to just one category.
                    let own = directory ? StorageItem(path: item.path, logicalBytes: 0, allocatedBytes: info.st_blocks * 512,
                                                      modified: item.modified) : item
                    report.totals[category, default: StorageGroup(group: category.rawValue, scope: root)].include(own, limit: 0)
                    if let ranking = Self.ranking(tool, parts: parts, directory: directory, category: category) {
                        report.rankings[ranking, default: StorageGroup(group: ranking.rawValue, scope: root)].include(item, limit: 10)
                    }
                }
                report.roots.append((root, status, status == .missing ? nil : knownHost))
            }
            return report
        }
    }

    private static func category(_ tool: Tool, parts: [String], directory: Bool, appSupport: Bool) -> Category {
        guard let first = parts.first else { return .other }
        let tree = directory || parts.count > 1
        if appSupport {
            if tool == .claudeDesktop && tree {
                if first == "vm_bundles" { return .virtualMachine }
                if first == "claude-code-sessions" { return .sessionRecords }
            }
            var cacheIndex = first == "Default" ? 1 : 0
            if parts.count > cacheIndex, parts[cacheIndex] == "Partitions" { cacheIndex += 2 }
            if parts.count > cacheIndex, (directory || parts.count > cacheIndex + 1),
               CacheTables.electronCaches.contains(parts[cacheIndex]) { return .caches }
            return .other
        }
        if tool == .codex {
            if tree {
                switch first {
                case "sessions": return .sessions
                case "archived_sessions": return .archives
                case "visualizations": return .visualizations
                case "generated_images": return .images
                case "sqlite": return .databases
                case "cache": return .caches
                default: break
                }
            } else if [".sqlite", ".sqlite-wal", ".sqlite-shm", ".sqlite-journal"].contains(where: { first.hasSuffix($0) }) {
                return .databases
            }
        } else if tree {
            switch first {
            case "projects":
                if parts.count >= 3, projectFolder(parts[1]) {
                    if parts[2] == "memory", directory || parts.count > 3 { return .memory }
                    if ClaudeProjects.isSessionID(parts[2]), directory || parts.count > 3 {
                        if parts.count >= 4, parts[3] == "subagents", directory || parts.count > 4 { return .subagents }
                        return .sessions
                    }
                    if parts.count == 3, !directory, ClaudeProjects.sessionID(ofTranscript: parts[2]) != nil { return .projectTranscripts }
                }
            case "file-history": return .fileHistory
            case "sessions": return .sessions
            case "debug": return .debug
            case "plugins": return .plugins
            case "cache": return .caches
            case "shell-snapshots": return .shellSnapshots
            default: break
            }
        }
        return .other
    }

    private static func projectFolder(_ name: String) -> Bool {
        name.hasPrefix("-") && ClaudeProjects.encode(name) == name
    }

    private static func ranking(_ tool: Tool, parts: [String], directory: Bool, category: Category) -> Ranking? {
        guard let name = parts.last else { return nil }
        switch tool {
        case .codex:
            if category == .visualizations, directory, parts.count == 5,
               datePath(parts[1...3]), ClaudeProjects.isSessionID(name) { return .visualizationIDs }
            let active = category == .sessions && parts.count == 5 && datePath(parts[1...3])
            if !directory, active || (category == .archives && parts.count == 2), name.hasPrefix("rollout-") {
                for suffix in [".jsonl", ".jsonl.zst"] where name.hasSuffix(suffix) {
                    let tail = name.dropLast(suffix.count).suffix(37)
                    if tail.first == "-", ClaudeProjects.isSessionID(String(tail.dropFirst())) { return .codexSessions }
                }
            }
        case .claudeCode:
            if directory, parts.count == 2, parts[0] == "projects", projectFolder(name) { return .claudeProjects }
        case .claudeDesktop:
            if category == .sessionRecords, !directory, parts.count == 4, name.hasPrefix("local_"), name.hasSuffix(".json"),
               ClaudeProjects.isSessionID(String(name.dropFirst(6).dropLast(5))) { return .desktopRecords }
        }
        return nil
    }

    private static func datePath(_ parts: ArraySlice<String>) -> Bool {
        guard zip(parts, [4, 2, 2]).allSatisfy({ part, length in
            part.utf8.count == length && part.utf8.allSatisfy { (48...57).contains($0) }
        }), let month = Int(parts[parts.startIndex + 1]), let day = Int(parts[parts.startIndex + 2]) else { return false }
        return (1...12).contains(month) && (1...31).contains(day)
    }
}
