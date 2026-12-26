import Foundation

/// macup's reports: one file per run in the log folder (macup_<date>.md; .log files are left by versions before 2.9.0).
/// 2.9's commands.sh `show_last`, `reports`, `report_mode`, `report_date`.
enum Reports {
    /// `macup last`: the newest report without its command output, which can be thousands of lines of brew.
    static func last(_ context: OneOff.Context) -> Data {
        guard let newest = Names.glob(context.env.logDir, "macup_*.md").max(by: older) else {
            return Data((context.i18n.translate("No reports yet. Run: macup check") + "\n").utf8)
        }
        let lines = Files.records(FileManager.default.contents(atPath: newest) ?? Data())
        var kept = lines.count, cut = false
        for (index, line) in lines.enumerated() where line.starts(with: Data("## ".utf8)) && index + 2 < lines.count && lines[index + 2] == Data("~~~~".utf8) {
            kept = index; cut = true
            break
        }
        var out = Data()
        for line in lines.prefix(kept) { out += line + [0x0A] }
        if cut { out += Data((Awk.unescape(context.i18n.format("The command output is at the end of %s", context.env.paths.tildify(newest))) + "\n").utf8) }
        return out
    }

    static func run(_ context: OneOff.Context) -> Int32 {
        let env = context.env, i18n = context.i18n, out = context.out
        let dir = env.logDir
        switch context.arguments.repArg {
        case "": break
        case "open":
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            _ = OneOff.runTool(["open", dir], context.shell)
            return 0
        case "clean":
            do { return try clean(context) }
            catch {
                out.write(i18n.translate("Could not list or measure all report files. Nothing removed.") + "\n")
                return 3
            }
        default:
            out.write("macup reports [clean|open] [--yes] [--json]\n")
            return 2
        }
        let mds = Names.glob(dir, "macup_*.md"), kb = du(ownFiles(dir), context.shell)
        if context.arguments.json {
            let reports = mds.map { file in
                entryJSON(file: file, mode: self.mode(file), kb: du([file, String(file.dropLast(3)) + ".log"], context.shell))
            }
            out.write("{\"schema\":1,\"folder\":\"\(JSON.str(dir))\",\"count\":\(mds.count),\"kb\":\(kb),\"reports\":[" + reports.joined(separator: ",") + "]}\n")
            return 0
        }
        guard let oldest = mds.first, let newest = mds.last else { out.write(i18n.translate("No reports yet. Run: macup check") + "\n"); return 0 }
        out.write(i18n.format("Reports: %s · %s · %s", mds.count, Size.hum(kb), env.paths.tildify(dir)) + "\n")
        out.write(i18n.format("Oldest: %s · newest: %s", date(oldest), date(newest)) + "\n")
        let days = Config.num(context.config.value("keep_reports_days", "30"), "30"), runs = Config.num(context.config.value("keep_reports", "20"), "20")
        out.write(i18n.format("Kept: %s days, at most %s runs (keep_reports_days, keep_reports in %s)", days, runs, env.paths.tildify(env.conf)) + "\n")
        out.write(i18n.translate("Remove them all: macup reports clean · open the folder: macup reports open") + "\n")
        return 0
    }

    private static func clean(_ context: OneOff.Context) throws -> Int32 {
        let env = context.env, i18n = context.i18n, out = context.out
        let dir = env.logDir
        // HOME may start with /var or /tmp. Never resolve a link below it.
        func directory() throws -> ReviewedTrash.Directory {
            guard let home = realpath(env.home, nil) else { throw ReviewedTrash.Failure.unavailable }
            defer { free(home) }
            guard let physical = String(validatingUTF8: home), physical != "/" else { throw ReviewedTrash.Failure.invalidPath }
            errno = 0
            return try ReviewedTrash.Directory(physical + dir.dropFirst(env.home.count))
        }

        let folder: ReviewedTrash.Directory
        do { folder = try directory() }
        catch ReviewedTrash.Failure.unavailable where errno == ENOENT {
            out.write(i18n.translate("Nothing to remove.") + "\n")
            return 0
        }
        let names = try AppFiles(device: folder.info.st_dev).names(folder)
        var files: [(name: String, stamp: ReviewedTrash.Stamp)] = []
        var expected = Data(), kb: Int64 = 0
        for name in names where Bash.starts(name, "macup_") && (Bash.ends(name, ".md") || Bash.ends(name, ".log")) {
            var info = stat()
            guard fstatat(folder.descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw ReviewedTrash.Failure.unavailable }
            guard info.st_mode & S_IFMT == S_IFREG else { continue }
            guard info.st_blocks >= 0, info.st_blocks < Int64.max else { throw ReviewedTrash.Failure.unavailable }
            let size = (info.st_blocks + 1) / 2
            guard size <= Int64.max - kb else { throw ReviewedTrash.Failure.unavailable }
            files.append((name, ReviewedTrash.Stamp(info)))
            kb += size
            // Match complete records, including tabs and newlines in the file name.
            expected.append(contentsOf: "\(size)\t\(dir)/\(name)\n".utf8)
        }
        guard try directory().chain == folder.chain else { throw ReviewedTrash.Failure.unavailable }
        guard !files.isEmpty else { out.write(i18n.translate("Nothing to remove.") + "\n"); return 0 }
        let paths = files.map { dir + "/" + $0.name }
        let result = context.shell.timedCapture(context.shell.probeSeconds, ["du", "-k"] + paths, stdin: .null)
        guard result.status == 0, result.data == expected, try directory().chain == folder.chain,
              files.allSatisfy({ folder.stamp($0.name) == $0.stamp }) else { throw ReviewedTrash.Failure.unavailable }

        out.write(i18n.format("Reports to remove: %s (%s) in %s", files.count, Size.hum(kb), env.paths.tildify(dir)) + "\n")
        if !context.arguments.yes {
            let answer = Terminal.available ? Terminal.ask(i18n.translate("Remove them? [y/N] ")) : ""
            guard Terminal.isYes(answer) else { out.write(i18n.translate("Nothing removed.") + "\n"); return 0 }
        }
        var failed = false
        for (name, stamp) in files {
            if (try? directory().chain) == folder.chain, folder.stamp(name) == stamp,
               unlinkat(folder.descriptor, name, 0) == 0 { continue }
            failed = true
            out.write(i18n.format("Could not remove report file: %s", JSON.quoted(name)) + "\n")
        }
        if failed { return 3 }
        out.write(i18n.translate("Removed.") + "\n")
        return 0
    }

    private static func ownFiles(_ dir: String) -> [String] {
        (Names.glob(dir, "macup_*.md") + Names.glob(dir, "macup_*.log")).filter { Files.isRegular($0, followingLinks: false) }
    }

    /// `ls -t` order: the newer file first, the same time by name.
    private static func older(_ left: String, than right: String) -> Bool {
        let leftTime = mtime(left), rightTime = mtime(right)
        if leftTime != rightTime { return leftTime < rightTime }
        return Names.ordered(right, left)
    }

    private static func mtime(_ path: String) -> Double {
        var info = stat()
        guard stat(path, &info) == 0 || lstat(path, &info) == 0 else { return 0 }
        return Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
    }

    /// du is the tool that knows the size on disk.
    static func entryJSON(file: String, mode: String?, kb: Int64) -> String {
        "{\"file\":\"\(JSON.str(file))\",\"date\":\"\(JSON.str(date(file)))\",\"mode\":\(mode.map { "\"\(JSON.str($0))\"" } ?? "null"),\"kb\":\(kb)}"
    }

    private static func du(_ files: [String], _ shell: Shell) -> Int64 {
        guard !files.isEmpty else { return 0 }
        let sum = Bash.lines(shell.capture(["du", "-k"] + files, seconds: shell.probeSeconds)?.output ?? "").reduce(0.0) { $0 + Awk.number(Awk.firstField($1)) }
        return Awk.int(sum)
    }

    /// `report_mode`: what line 3 says after "Mode: " (check, all, clean+deep, …), nil when it says nothing sed would match.
    static func mode(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let lines = Files.records(data)
        guard lines.count > 2, let line = String(data: lines[2], encoding: .utf8), let colon = line.firstIndex(of: ":") else { return nil }
        let rest = line[line.index(after: colon)...]
        guard rest.hasPrefix(" ") else { return nil }
        let mode = rest.dropFirst().prefix { ("a"..."z").contains($0) || $0 == "+" }
        guard rest.dropFirst(1 + mode.count).hasPrefix(" · macup ") else { return nil }
        return String(mode)
    }

    /// `report_date`: macup_2026-11-01_10-00-00.md → 2026-11-01 10:00.
    static func date(_ path: String) -> String {
        var base = path.range(of: "/macup_", options: .backwards).map { String(path[$0.upperBound...]) } ?? path
        if let dot = base.lastIndex(of: ".") { base = String(base[..<dot]) }
        let day = base.firstIndex(of: "_").map { String(base[..<$0]) } ?? base
        let time = Bash.substitution(Bash.echo(base.firstIndex(of: "_").map { String(base[base.index(after: $0)...]) } ?? base))
        func cut(_ number: Int) -> String {
            let fields = time.split(separator: "-", omittingEmptySubsequences: false)
            guard fields.count > 1 else { return time }
            return number <= fields.count ? String(fields[number - 1]) : ""
        }
        return "\(day) \(cut(1)):\(cut(2))"
    }
}
