import Darwin
import Foundation

/// One run at a time: the lock of 2.9's arguments.sh, a folder with a pid file. A 2.9 run and a 3.0 run use the same one,
/// so a scheduled check of either version and a run of the other still exclude each other.
public struct RunLock {
    public let dir: String
    /// False when the pid could not be written: the run goes on without a lock, as 2.9's did.
    public let held: Bool

    public enum Result {
        case acquired(RunLock)
        /// Another macup holds it: its pid as the file has it.
        case busy(pid: String)
    }

    /// What run holds the lock, in the file `run` next to `pid`, so a program that is refused can say what it waits for.
    /// macup 3.4 and older write no such file.
    public struct About: Equatable {
        public var mode: String
        /// app, schedule or terminal.
        public var by: String
        /// "2026-12-03 14:02", local time.
        public var started: String

        public init(mode: String, by: String, started: String) {
            self.mode = mode
            self.by = by
            self.started = started
        }

        public static func read(_ dir: String) -> About? {
            guard let data = FileManager.default.contents(atPath: dir + "/run") else { return nil }
            var fields: [String: String] = [:]
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                guard let equals = line.firstIndex(of: "=") else { continue }
                fields[String(line[..<equals])] = String(line[line.index(after: equals)...])
            }
            return About(mode: fields["mode"] ?? "", by: fields["by"] ?? "", started: fields["started"] ?? "")
        }

        var text: String { "mode=\(mode)\nby=\(by)\nstarted=\(started)\n" }
    }

    /// Takes the lock in `stateDir`/lock; a lock whose pid no longer runs was left by a run that was killed and is taken over.
    public static func acquire(stateDir: String, pid: pid_t = getpid(), about: About? = nil) -> Result {
        let dir = stateDir + "/lock"
        Interrupt.check()
        if mkdir(dir, 0o777) != 0 {
            var other = holder(dir)
            // the run that made the folder writes its pid a moment later (2.9 and 3.4 too)
            for _ in 0..<20 where other.isEmpty && young(dir) {
                usleep(50_000)
                Interrupt.check()
                other = holder(dir)
            }
            if !other.isEmpty, alive(other) { return .busy(pid: other) }
            if other.isEmpty, young(dir) { return .busy(pid: "?") }
            // one takeover at a time, and only of the lock judged stale: another run that saw it may have replaced it by now
            let busy = Result.busy(pid: other.isEmpty ? "?" : other)
            let take = open(stateDir + "/lock.take", O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
            guard take >= 0 else { return busy }
            defer { close(take) }
            var delay: useconds_t = 250
            while flock(take, LOCK_EX | LOCK_NB) != 0 {
                guard errno == EWOULDBLOCK || errno == EINTR else { return busy }
                usleep(delay)
                delay = min(50_000, delay * 2)
                Interrupt.check()
                let now = holder(dir)
                if !now.isEmpty, now != other { return .busy(pid: now) }
            }
            Interrupt.check()
            if access(dir, F_OK) == 0 {
                let now = holder(dir)
                guard now == other, !(now.isEmpty && young(dir)) else { return .busy(pid: now.isEmpty ? "?" : now) }
                try? FileManager.default.removeItem(atPath: dir)
            }
            guard mkdir(dir, 0o777) == 0 else { return .busy(pid: holder(dir).isEmpty ? "?" : holder(dir)) }
            return written(dir, pid, about)
        }
        return written(dir, pid, about)
    }

    /// The pid goes in while a takeover still excludes the others, so the next one finds it.
    private static func written(_ dir: String, _ pid: pid_t, _ about: About?) -> Result {
        let held = (try? "\(pid)\n".write(toFile: dir + "/pid", atomically: false, encoding: .utf8)) != nil
        if held, let about { try? about.text.write(toFile: dir + "/run", atomically: false, encoding: .utf8) }
        return .acquired(RunLock(dir: dir, held: held))
    }

    private static func holder(_ dir: String) -> String {
        Bash.substitution(String(decoding: FileManager.default.contents(atPath: dir + "/pid") ?? Data(), as: UTF8.self))
    }

    /// Changed in the last 10 seconds; a date in the future (a clock that was wrong) counts as old.
    private static func young(_ dir: String) -> Bool {
        var info = stat()
        return stat(dir, &info) == 0 && (0..<10).contains(time(nil) - info.st_mtimespec.tv_sec)
    }

    /// `kill -0 pid`: the process exists and macup may signal it (another user's process does not count).
    static func alive(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n"))
        guard let processID = Int32(trimmed) else { return false }
        return kill(processID, 0) == 0
    }

    /// `unlock`.
    public func release() {
        guard held else { return }
        try? FileManager.default.removeItem(atPath: dir)
    }
}
