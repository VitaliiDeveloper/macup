public struct Candidate {
    public enum Kind: String { case empty, rm, trash, cmd }

    public var task: String
    public var level: Int
    public var auto: Bool
    public var label: String
    /// nil while its du still runs in the background, until settle.
    public var kb: Int64?
    public var kind: Kind
    public var paths: String
    public var proc: String
    public var measureDir: String
    public var open: String
    public var info: String
    public var key: String
    public var sudo = false
    public var leftoverPaths = ""
    public var busy = false
    /// Chat sessions: each one is checked at execute time and skipped whole while in use, instead of the whole candidate.
    public var perPathBusy = false
    /// The app it belongs to, for another program's caption; empty for logs, thumbnails and the Trash.
    public var name = ""

    /// Picked leftovers go to the Trash too.
    public var movesToTrash: Bool {
        kind == .trash || (kind == .cmd && ["orph:", "odata:", "devc:", "appc:", "wt:"].contains(where: paths.hasPrefix))
    }

    public enum Action: String { case delete, trash, stop }

    /// What a clean does with the item, for --json.
    public var action: Action { task == Strays.task ? .stop : movesToTrash ? .trash : .delete }

    /// Taken only by its own number (Pick): data or a running program, not a cache. Such rows keep their own order below
    /// the caches in a check's list.
    public var numberOnly: Bool { task == Strays.task || task.hasPrefix("clean.ai_chats_") || task == "clean.editor_workspaces" }
    public var guarded: Bool {
        task.hasPrefix("clean.orphan_") || task == "clean.dev_containers" || task == Leftovers.appContainersTask || task == Cleaners.worktreeTask
    }

    public var visible: Bool {
        if ["clean.ai_tools", "clean.editor_workspaces", "clean.ai_chats_gone", "clean.ai_chats_old"].contains(task) { return true }
        return (kb ?? 0) >= 1024 || (kind == .cmd && !auto) || task == "clean.profiles" || task == "clean.dev_containers" || task == Leftovers.appContainersTask
    }
}

public final class Candidates {
    public var list: [Candidate] = []
    public private(set) var covered = ""

    public func cover(_ paths: String) { covered += paths + "\n" }

    /// The indexes of `list` in the order a check shows them, numbers, pick and --json alike: caches safe, standard, aggressive,
    /// then those only a pick takes, then the data rows as they were found. A clean keeps the order the cleaners gave: the Trash
    /// is emptied before what later rows move to it.
    static func shown(_ list: [Candidate]) -> [Int] {
        func rank(_ candidate: Candidate) -> Int { candidate.numberOnly || candidate.guarded ? 5 : candidate.auto ? candidate.level : 4 }
        return list.indices.sorted { (rank(list[$0]), $0) < (rank(list[$1]), $1) }
    }

    /// The same item gets the same key on the next run, so --pick can name it.
    static func key(task: String, source: String) -> String {
        "\(task):\(cksum(Array(source.utf8)))"
    }

    static func cksum(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0
        func feed(_ byte: UInt8) {
            crc ^= UInt32(byte) << 24
            for _ in 0..<8 { crc = crc & 0x8000_0000 != 0 ? (crc << 1) ^ 0x04C1_1DB7 : crc << 1 }
        }
        bytes.forEach(feed)
        var length = bytes.count
        while length > 0 { feed(UInt8(length & 0xFF)); length >>= 8 }
        return ~crc
    }
}

public extension Run {
    func register(task: String, level: Int, label: String, kb: Int64?, kind: Candidate.Kind, paths: String, proc: String = "",
                  measureDir: String = "", open: String = "", info: String = "", keySource: String = "", manual: Bool = false,
                  perPathBusy: Bool = false, name: String = "") {
        guard taskAllowed(task) else { return }
        let source = keySource.isEmpty ? "\(kind.rawValue)|\(paths)" : keySource
        candidates.list.append(Candidate(task: task, level: level, auto: self.task(task) && !manual, label: label, kb: kb, kind: kind,
                                         paths: paths, proc: proc, measureDir: measureDir, open: open, info: info,
                                         key: Candidates.key(task: task, source: source), perPathBusy: perPathBusy, name: name))
        if kind != .cmd { candidates.cover(paths) }
    }

    func registerMore(label: String, level: Int, kb: Int64, paths: String, open: String) -> Bool {
        guard let index = candidates.list.firstIndex(where: { $0.label == label && $0.level == level && $0.kind == .empty && $0.kb != nil }) else { return false }
        candidates.list[index].kb! += kb
        candidates.list[index].paths += "\n" + paths
        let before = candidates.list[index].open
        candidates.list[index].open = before + (before.isEmpty ? "" : "\n") + open
        candidates.cover(paths)
        return true
    }

    func settle() {
        candidates.list = candidates.list.compactMap { candidate in
            guard candidate.kb == nil else { return candidate }
            measuring(candidate.task, candidate.name)
            var sized = candidate
            let size = measure.get(candidate.kind == .cmd ? candidate.measureDir : candidate.paths)
            sized.kb = size
            return candidate.kind == .empty && size < 5120 ? nil : sized
        }
    }
}
