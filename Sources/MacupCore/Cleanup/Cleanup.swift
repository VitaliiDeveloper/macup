import Darwin
import Foundation

/// 2.9's cleanup.sh: every cleaner registers a candidate (what, how big, how risky); then the chosen ones run (Execute.swift).
public enum Cleanup {
    static func run(_ run: Run) {
        guard run.wantsCleanup else { return }
        Cleaners.register(run)
        Leftovers.registerCandidates(run)
        Leftovers.registerAppContainers(run)
        Strays.register(run)
        run.settle()
        if run.arguments.dry {
            markBusy(run)
            // only now are sizes and busy final: each item once, as the result lists it
            for index in Candidates.shown(run.candidates.list) { run.events?.send("{\"event\":\"found\"," + json(run, run.candidates.list[index]).dropFirst()) }
        }
        for candidate in run.candidates.list where candidate.visible && !candidate.busy && !candidate.task.hasPrefix("clean.orphan_") {
            let size = candidate.kb ?? 0
            let inClean = candidate.auto && candidate.level <= run.settings.level
            // what goes to the Trash frees nothing until the Trash is emptied
            if inClean, candidate.kind == .trash { run.potTrash += size } else if inClean { run.potAuto += size } else { run.potMore += size }
        }
        run.potMore += Leftovers.total(run)   // counted together: their entries can share a folder
        if run.cleans, !run.arguments.pick.isEmpty {
            Pick.keys(run)
        } else if run.cleans {
            run.out.beginSection("Cleanup")
            for index in run.candidates.list.indices where run.candidates.list[index].auto && run.candidates.list[index].level <= run.settings.level {
                execute(run, index)
            }
            if !run.didClean { run.out.info("Nothing to clean at level %s", levelWord(run.settings.level, run.out.i18n)) }
        } else {
            run.out.beginSection("What can be cleaned")
            Leftovers.noteUnread(run)
            list(run)
        }
    }

    static func registerFolder(_ run: Run, task: String, level: Int, label: String, path: String, busy: String) {
        guard run.taskAllowed(task), Run.isDirectory(path), !Run.isSymlink(path), run.safePaths.allows(path) else { return }
        var size: Int64?   // nil: sized by settle, its du runs meanwhile
        if !run.measure.has(path) {
            size = run.kb(path)
            if size! < 5120 { return }
        }
        run.register(task: task, level: level, label: run.out.i18n.translate(label), kb: size, kind: .empty, paths: path, proc: busyPattern(busy))
    }

    static let xcodeBusy = "/Xcode[^/]*\\.app/Contents/MacOS/Xcode|(^|/)xcodebuild( |$)"

    static func busyPattern(_ name: String) -> String {
        switch name {
        case "xcode": xcodeBusy
        case "cargo": "(^|/)(cargo|rustc)( |$)"
        case "poetry": "(^|/)poetry( |$)"
        case "maven": "plexus\\.classworlds|(^|/)mvnd?( |$)"
        case "deno": "(^|/)deno( |$)"
        case "npx": "/\\.npm/_npx/"   // MCP servers and CLIs started with npx run from there
        default: name
        }
    }

    /// Only pgrep's "no match" (1) is not running: a pgrep that failed could not tell.
    static func running(_ run: Run, _ pattern: String) -> Bool {
        !pattern.isEmpty && run.shell.tl(run.probeSeconds, ["pgrep", "-f", pattern], stdout: .null, stderr: .null) != 1
    }

    /// lsof_snap: the n lines (open files) of lsof for this user's processes, after a first line "lsof"; nil when lsof could
    /// not tell. macOS's own watchers (UserEventAgent, Spotlight, fseventsd) keep folders open whether or not their app runs:
    /// their files are left out.
    static func openFiles(_ shell: Shell) -> [String]? {
        guard let answer = shell.capture(["lsof", "-n", "-P", "-Fcn", "-u", String(getuid())], stdin: .inherit, seconds: shell.probeSeconds),
              answer.status == 0, !answer.output.isEmpty else { return nil }
        let output = answer.output
        var watcher = false
        return ["lsof"] + Bash.lines(output).filter { line in
            if line.hasPrefix("p") { watcher = false }
            if line.hasPrefix("c") { watcher = watchers.contains(String(line.dropFirst())) }
            return line.hasPrefix("n") && !watcher
        }
    }

    static let watchers: Set<String> = ["UserEventAgent", "mds", "mds_stores", "mdworker", "mdworker_shared", "fseventsd", "revisiond", "backupd", "quicklookd"]

    /// open_in: a process has a file open in one of the folders or works in it, or lsof cannot tell (a fresh look unless one
    /// is given). lsof gives paths with links resolved.
    static func openIn(_ shell: Shell, _ folders: String, snapshot: [String]? = nil) -> Bool {
        guard !folders.isEmpty else { return false }
        guard let files = snapshot ?? openFiles(shell) else { return true }
        return Bash.lines(folders).contains { folder in
            !folder.isEmpty && Set([folder, PythonPath.realpath(folder)]).contains { name in
                let inside = Array("n\(name)/".utf8), itself = Array("n\(name)".utf8)
                return files.contains { file in
                    // memmem: firstRange walked 40,000 lsof lines byte by byte, seconds for each of 40 containers
                    var file = file
                    return file.withUTF8 { bytes in
                        bytes.elementsEqual(itself) || (bytes.count >= inside.count && memmem(bytes.baseAddress, bytes.count, inside, inside.count) != nil)
                    }
                }
            }
        }
    }

    /// What is in use right now is said in the list and left out of the totals; execute asks again before it cleans.
    /// lsof that cannot tell makes the cleanup skip a folder, but the list does not call it in use.
    static func markBusy(_ run: Run) {
        let files = run.candidates.list.contains { !$0.open.isEmpty } ? openFiles(run.shell) : nil
        for index in run.candidates.list.indices {
            let candidate = run.candidates.list[index]
            run.candidates.list[index].busy = running(run, candidate.proc) || files.map { openIn(run.shell, candidate.open, snapshot: $0) } ?? false
        }
    }

    static func levelWord(_ level: Int, _ i18n: I18n) -> String {
        i18n.translate(level == 1 ? "safe" : level == 2 ? "standard" : "aggressive")
    }

    static func levelName(_ level: Int) -> String { level == 1 ? "safe" : level == 2 ? "standard" : "aggressive" }

    static func list(_ run: Run) {
        let out = run.out, colors = out.colors
        var number = 0, headed = Set<String>()
        for candidate in Candidates.shown(run.candidates.list).map({ run.candidates.list[$0] }) where candidate.visible {
            let group = candidate.task.hasPrefix("clean.orphan_") ? "clean.orphan_" : candidate.task
            if headed.insert(group).inserted, let header = header(run, candidate.task) {
                out.flush()
                out.write("\n")
                out.write("\(colors.cl)  \(colors.bold)\(header)\(colors.reset)\n")
                out.md("")
                out.md("**\(header)**")
            }
            number += 1
            var tag = candidate.auto ? "" : " " + out.i18n.translate("(only if you pick it)")
            if candidate.busy { tag += " " + out.i18n.translate("(in use now — skipped until it is closed)") }
            out.flush()
            let color = candidate.level == 1 ? colors.green : candidate.level == 2 ? colors.yellow : colors.red
            // a program left running holds memory, said in its label, and nothing on disk
            let word = levelWord(candidate.level, out.i18n), size = candidate.task == Strays.task ? "" : Size.hum(candidate.kb ?? 0)
            out.write("\(colors.cl)  \(String(repeating: " ", count: max(0, 3 - String(number).count)))\(number)  \(color)\(Text.pad(word, 11))\(colors.reset) "
                      + "\(String(repeating: " ", count: max(0, 9 - size.utf8.count)))\(size)  \(candidate.label)\(colors.dim)\(tag)\(colors.reset)\n")
            out.md("- \(number). [\(word)] \(candidate.label)\(size.isEmpty ? "" : ": " + size)\(tag)")
            for line in Bash.lines(candidate.info) where !line.isEmpty {
                if line.hasPrefix("@") { out.md("    - `\(line.dropFirst())`") } else {
                    out.write("\(colors.cl)        \(colors.dim)\(line)\(colors.reset)\n")
                    out.md("    - \(line)")
                }
            }
        }
    }

    static func header(_ run: Run, _ task: String) -> String? {
        let i18n = run.out.i18n
        func found(_ belongs: (String) -> Bool) -> String { String(run.candidates.list.filter { $0.visible && belongs($0.task) }.count) }
        if task.hasPrefix("clean.orphan_") {
            return i18n.format("Leftovers of deleted apps — found %s, total %s", args: [found { $0.hasPrefix("clean.orphan_") }, Size.hum(Leftovers.total(run))])
        }
        return task == Strays.task ? i18n.format("Programs left running after what started them quit — found %s", args: [found { $0 == Strays.task }]) : nil
    }

    static func outcomesJSON(_ run: Run, full: Bool = false) -> String {
        "[" + run.outcomes.map { $0.json(full: full) }.joined(separator: ",") + "]"
    }

    static func json(_ run: Run) -> String {
        guard run.arguments.dry else { return "[]" }
        return "[" + Candidates.shown(run.candidates.list).map { json(run, run.candidates.list[$0]) }.joined(separator: ",") + "]"
    }

    /// One item of `cleanable`; --events adds the app it belongs to.
    static func json(_ run: Run, _ candidate: Candidate) -> String {
        let inClean = candidate.auto && candidate.level <= run.settings.level
        let name = run.events == nil ? "" : "\"name\":\"\(JSON.text(candidate.name))\","
        return "{\"key\":\"\(candidate.key)\",\"task\":\"\(candidate.task)\",\"level\":\"\(levelName(candidate.level))\",\"kb\":\(candidate.kb ?? 0),"
            + "\"opt_in\":\(!candidate.auto),\"in_clean\":\(inClean),\"hidden\":\(!candidate.visible),\"busy\":\(candidate.busy),\"action\":\"\(candidate.action.rawValue)\","
            + name + "\"text\":\"\(JSON.str(candidate.label))\"}"
    }
}

extension Run {
    var safePaths: SafePaths { SafePaths(home: env.home, projectDirs: settings.projectDirs) }
}
