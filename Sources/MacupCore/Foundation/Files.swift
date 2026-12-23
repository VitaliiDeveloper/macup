import Foundation

/// Files as 2.9's tests and tools saw them.
enum Files {
    /// `[ -f ]`, through symlinks; with `followingLinks: false`, find's `-type f`.
    static func isRegular(_ path: String, followingLinks: Bool = true) -> Bool {
        var info = stat()
        let found = followingLinks ? stat(path, &info) : lstat(path, &info)
        return found == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// `[ -s path ]`
    static func hasContent(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_size > 0
    }

    static func find(_ run: Run, _ arguments: [String]) -> (status: Int32, lines: [String]) {
        let result = run.shell.timedCapture(run.log.stepSeconds, ["find"] + arguments + ["-print0"], stdin: .null)
        guard result.data.isEmpty || result.data.last == 0,
              let output = String(data: result.data, encoding: .utf8) else { return (1, []) }
        return (result.status, output.utf8.split(separator: 0).map { String(decoding: $0, as: UTF8.self) })
    }

    /// The records awk reads: a last newline ends the last line, it does not start another.
    static func records(_ data: Data) -> [Data] {
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false).map { Data($0) }
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }
}

extension Files {
    /// The size of a file in bytes; 0 when there is none.
    static func size(_ path: String) -> Int {
        var info = stat()
        return stat(path, &info) == 0 ? Int(info.st_size) : 0
    }

    /// What a file holds from that byte on.
    static func tail(_ path: String, from offset: Int) -> String {
        guard let data = FileManager.default.contents(atPath: path), offset < data.count else { return "" }
        return String(decoding: data.dropFirst(offset), as: UTF8.self)
    }
}
