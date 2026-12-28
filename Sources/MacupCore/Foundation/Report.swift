import Darwin
import Foundation

/// A run's files (2.9's arguments.sh): the report `macup_<date>.md` in the log folder, and while the run lasts a temporary
/// body `$TMPDIR/macup.XXXXXX` with `.raw` (what the commands print) next to it. The names are 2.9's, so either
/// version tidies what a killed run of the other left behind.
public struct Report {
    public let path: String
    public let body: String
    public var raw: String { body + ".raw" }

    /// `macup_<YYYY-mm-dd_HH-MM-SS>.md`, with `_<pid>` when a run in the same second already has that name.
    public static func path(logDir: String, date: Date = Date(), pid: pid_t = getpid()) -> String {
        let stamp = Report.stamp(date)
        let candidate = "\(logDir)/macup_\(stamp).md"
        return FileManager.default.fileExists(atPath: candidate) ? "\(logDir)/macup_\(stamp)_\(pid).md" : candidate
    }

    static func stamp(_ date: Date) -> String {
        var seconds = time_t(date.timeIntervalSince1970)
        var tm = tm()
        localtime_r(&seconds, &tm)
        var buf = [CChar](repeating: 0, count: 32)
        strftime(&buf, buf.count, "%Y-%m-%d_%H-%M-%S", &tm)
        return String(cString: buf)
    }

    /// Creates the temporary body (`mktemp "${TMPDIR:-/tmp}/macup.XXXXXX"`).
    public static func create(env: Env, date: Date = Date()) -> Report? {
        var template = Array("\(env.tmpDir)/macup.XXXXXX".utf8CString)
        let fd = mkstemp(&template)
        guard fd >= 0 else { return nil }
        close(fd)
        return Report(path: path(logDir: env.logDir, date: date), body: String(cString: template))
    }

    // HOME may start with /var or /tmp. Never resolve a link below it.
    static func directory(_ path: String, env: Env) throws -> ReviewedTrash.Directory {
        guard Bash.starts(path, env.home + "/"), let home = realpath(env.home, nil) else { throw ReviewedTrash.Failure.unavailable }
        defer { free(home) }
        guard let physical = String(validatingUTF8: home), physical != "/" else { throw ReviewedTrash.Failure.invalidPath }
        errno = 0
        let suffix = String(decoding: path.utf8.dropFirst(env.home.utf8.count), as: UTF8.self)
        return try ReviewedTrash.Directory(physical + suffix)
    }

    static func isReport(_ name: String) -> Bool {
        Bash.starts(name, "macup_") && (Bash.ends(name, ".md") || Bash.ends(name, ".log"))
    }

    static func remove(_ name: String, matching stamp: ReviewedTrash.Stamp, in folder: ReviewedTrash.Directory, env: Env) -> Bool {
        guard (try? directory(env.logDir, env: env).chain) == folder.chain, folder.stamp(name) == stamp else { return false }
        return unlinkat(folder.descriptor, name, 0) == 0
    }
}

/// macup tidies up after itself on every run, a check too (`tidy_own`): its reports are its own files, not the Mac's.
/// Reports older than keep_reports_days go, never more than keep_reports runs stay; the history keeps its last 500 lines,
/// the schedule's log its last 200; temporary files a killed run left behind go after a day.
public enum Tidy {
    public static func run(env: Env, settings: Settings, shell: Shell) {
        // only an explicit skip: --only check.disk still tidies up
        if Selection(settings).skipped("clean.reports") { return }
        pruneReports(env: env, settings: settings)
        trim(env.history, keep: 500, env: env)
        trim(env.logDir + "/schedule.log", keep: 200, env: env)
        let six = String(repeating: "[A-Za-z0-9]", count: 6)
        _ = shell.tl(0, ["find", env.tmpDir + "/", "-maxdepth", "1", "-type", "f", "-user", String(getuid()),
                         "(", "-name", "macup.\(six)", "-o", "-name", "macup.\(six).*", "-o", "-name", "macup-lang.??????", "-o", "-name", "macup-rc.??????", ")",
                         "!", "-name", "macup.sha256", "-mtime", "+1", "-delete"], stdin: .inherit, stdout: .inherit, stderr: .null)
    }

    private static func pruneReports(env: Env, settings: Settings) {
        guard let folder = try? Report.directory(env.logDir, env: env),
              let names = try? AppFiles(device: folder.info.st_dev).names(folder) else { return }
        let now = time(nil)
        var reports = [String]()
        var files = [Data: ReviewedTrash.Stamp]()
        for name in names where Report.isReport(name) {
            guard let stamp = folder.stamp(name), stamp.mode & S_IFMT == S_IFREG, stamp.links == 1 else { continue }
            // find -mtime +N counts complete 24-hour periods.
            if (now - stamp.modified) / 86_400 > settings.keepReportsDays {
                _ = Report.remove(name, matching: stamp, in: folder, env: env)
                continue
            }
            files[Data(name.utf8)] = stamp
            if Bash.ends(name, ".md") { reports.append(name) }
        }
        // Reserve one slot for this run. Versions before 2.9 kept command output in a paired log.
        let keep = max(0, settings.keepReports - 1)
        guard reports.count > keep else { return }
        for report in Names.lsReversed(reports).dropFirst(keep) {
            guard let stamp = files[Data(report.utf8)], Report.remove(report, matching: stamp, in: folder, env: env) else { continue }
            let log = String(decoding: report.utf8.dropLast(3), as: UTF8.self) + ".log"
            if let paired = files[Data(log.utf8)] { _ = Report.remove(log, matching: paired, in: folder, env: env) }
        }
    }

    /// Keeps the last `keep` lines of a file that has more than twice as many; the file stays the same file.
    static func trim(_ path: String, keep: Int, env: Env) {
        let directory = Measure.parent(path), name = SafePaths.lastName(path)
        guard let folder = try? Report.directory(directory, env: env),
              let stamp = folder.stamp(name), stamp.mode & S_IFMT == S_IFREG, stamp.links == 1 else { return }
        let descriptor = openat(folder.descriptor, name, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, ReviewedTrash.Stamp(info) == stamp,
              let contents = try? handle.readToEnd(), Bash.lineCount(contents) > keep * 2 else { return }
        let tail = lastLines(contents, keep)
        guard (try? Report.directory(directory, env: env).chain) == folder.chain, folder.stamp(name) == stamp else { return }
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: tail)
            try handle.truncate(atOffset: UInt64(tail.count))
        } catch { return }
    }

    /// `tail -n keep`: a last line without a newline counts as a line.
    static func lastLines(_ data: Data, _ keep: Int) -> Data {
        let bytes = [UInt8](data)
        var end = bytes.count
        if end > 0, bytes[end - 1] == 0x0A { end -= 1 }
        var count = 0, index = end
        while index > 0 {
            if bytes[index - 1] == 0x0A { count += 1; if count == keep { break } }
            index -= 1
        }
        return Data(bytes[index...])
    }
}
