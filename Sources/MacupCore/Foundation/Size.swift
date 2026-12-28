import Darwin

/// Sizes in KB, as 2.9's core.sh's `kb`, `hum`, `tokb` and `tokb10` give them.
public enum Size {
    /// `kb`: what `du -sk` says for a path, 0 when it does not exist. du is called as a tool, never re-implemented.
    /// `seconds`: du is stopped after that long, and the size is 0, as for a path that is not there (0: no limit).
    public static func kb(_ path: String, shell: Shell, seconds: Int = 0) -> Int64 {
        guard access(path, F_OK) == 0, let out = shell.capture(["du", "-sk", path], seconds: seconds)?.output else { return 0 }
        var sum = 0.0
        for line in Bash.lines(out) where !line.isEmpty {
            sum += Awk.number(Awk.firstField(line))
        }
        return addingKB(0, Awk.int(sum)) ?? 0
    }

    // A du result and its running total must both fit in a signed byte count.
    static func addingKB(_ total: Int64, _ additional: Int64) -> Int64? {
        guard total >= 0, additional >= 0, additional <= Int64.max / 1024 - total else { return nil }
        return total + additional
    }

    /// `hum`: KB as Finder shows it, in decimal units ("1.2 GB", "340 MB", "12 KB"). Takes what bash would pass, text included.
    public static func hum(_ kilobytes: String) -> String {
        let kilobytes = kilobytes.isEmpty ? "0" : kilobytes
        var sign = ""
        var value = Awk.number(kilobytes)
        if Awk.lessThanZero(kilobytes) { sign = "-"; value = -value }
        let bytes = value * 1024
        if Awk.ge(bytes, 1e9) { return sign + Awk.format("%.1f GB", bytes / 1e9) }
        if Awk.ge(bytes, 1e6) { return sign + Awk.format("%.0f MB", bytes / 1e6) }
        return sign + String(Awk.int(bytes / 1e3)) + " KB"
    }

    public static func hum(_ kilobytes: Int64) -> String { hum(String(kilobytes)) }

    /// `tokb`: "1.5GB" (binary units, as `du -h` prints them) → KB.
    public static func tokb(_ text: String) -> String {
        convert(text) { unit in
            switch unit { case "TB": 1_073_741_824; case "GB": 1_048_576; case "MB": 1024; case "KB": 1; default: 0 }
        } scale: { $0 }
    }

    /// `tokb10`: "1.5GB" in decimal units, as Docker counts → KB.
    public static func tokb10(_ text: String) -> String {
        convert(text) { unit in
            switch unit { case "TB": 1e12; case "GB": 1e9; case "MB": 1e6; case "KB": 1e3; case "B": 1; default: 0 }
        } scale: { $0 / 1024 }
    }

    /// One `printf "%d"` per line of input, as awk runs its action on every record of `echo "$1"`.
    private static func convert(_ text: String, unit: (String) -> Double, scale: (Double) -> Double) -> String {
        Awk.records(echoing: text).map { rec -> String in
            let field = Awk.firstField(rec)
            let suffix = Awk.upper(String(field.unicodeScalars.filter { !("0"..."9").contains($0) && $0 != "." }))
            return String(Awk.int(scale(Awk.number(field) * unit(suffix))))
        }.joined()
    }
}

extension Size {
    /// What `du -sk` counts (512-byte blocks) over a walk that never follows a symlink, the newest mtime in it (Int.max when
    /// something in it cannot be read, so it never looks old) and whether an entry below the path has one of `flagged`'s names,
    /// compared in lowercase. Native, because an AI chats candidate can hold thousands of paths.
    static func walk(_ path: String, flagged: Set<String> = []) -> (kb: Int64, newest: Int, flagged: Bool) {
        var blocks: Int64 = 0, newest = 0, found = false
        path.withCString { root in
            var roots: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: root), nil]
            guard let tree = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return }
            defer { fts_close(tree) }
            while let entry = fts_read(tree) {
                let info = Int32(entry.pointee.fts_info)
                if info == FTS_DNR || info == FTS_ERR || (info == FTS_NS && entry.pointee.fts_errno != ENOENT) { newest = Int.max }
                guard info != FTS_DP, info != FTS_NS, info != FTS_ERR, let stats = entry.pointee.fts_statp else { continue }
                if !flagged.isEmpty, entry.pointee.fts_level > 0, let full = entry.pointee.fts_path,
                   flagged.contains(SafePaths.lastName(String(cString: full)).lowercased()) { found = true }
                blocks += Int64(stats.pointee.st_blocks)
                newest = max(newest, Int(stats.pointee.st_mtimespec.tv_sec))
            }
        }
        return (blocks / 2, newest, found)
    }

    static func kbMany(_ paths: [String]) -> Int64 {
        paths.reduce(0) { $0 + walk($1).kb }
    }
}
