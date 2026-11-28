import Darwin
import Foundation

struct MemoryHint: Equatable {
    enum Reason: Equatable { case missingPath(String), untouched(days: Int), brokenIndexLink(String) }

    let file: String
    let reason: Reason
}

/// Report only: hints that a Claude Code memory may no longer be true. Nothing in a memory folder is ever changed.
enum MemoryScan {
    static let pathPattern = try! NSRegularExpression(pattern: "(~|/Users/[^/\\s]+)/[\\w./-]+")
    static let linkPattern = try! NSRegularExpression(pattern: "\\]\\(([^)\\s]+)\\)")
    static let maxRead = 1 << 20

    static func files(_ memory: String) -> [String] {
        guard let walker = FileManager.default.enumerator(atPath: memory) else { return [] }
        var found: [String] = []
        while let name = walker.nextObject() as? String {
            if walker.fileAttributes?[.type] as? FileAttributeType == .typeRegular { found.append(name) }
        }
        return found.sorted(by: Names.codePointOrder)
    }

    static func text(_ path: String) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: maxRead)) ?? Data(), as: UTF8.self)
    }

    static func hints(memory: String, home: String, untouchedDays: Int, now: Date) -> [MemoryHint] {
        files(memory).flatMap { name -> [MemoryHint] in
            let path = memory + "/" + name, content = text(path)
            var reasons: [MemoryHint.Reason] = []
            for mentioned in mentionedPaths(content) where !reasons.contains(.missingPath(mentioned)) {
                if missing(mentioned.hasPrefix("~/") ? home + mentioned.dropFirst() : mentioned) { reasons.append(.missingPath(mentioned)) }
            }
            if name == "MEMORY.md" {
                for link in links(content) where !link.contains(":") && !link.hasPrefix("/") && !link.hasPrefix("#") {
                    let target = Cleaners.percentDecoded(String(link.prefix { $0 != "#" }))
                    if missing(memory + "/" + target), !reasons.contains(.brokenIndexLink(target)) { reasons.append(.brokenIndexLink(target)) }
                }
            }
            var info = stat()
            if lstat(path, &info) == 0 {
                let days = Int(now.timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec)) / 86400
                if days >= untouchedDays { reasons.append(.untouched(days: days)) }
            }
            return reasons.map { MemoryHint(file: name, reason: $0) }
        }
    }

    /// Paths in the text, without trailing punctuation. One followed straight by a space may go on past it ("Application
    /// Support"), so it is left out rather than called gone.
    static func mentionedPaths(_ content: String) -> [String] {
        let text = content as NSString
        return pathPattern.matches(in: content, range: NSRange(location: 0, length: text.length)).compactMap { match in
            let end = NSMaxRange(match.range), found = text.substring(with: match.range)
            var path = found
            while let last = path.last, ".,)".contains(last) { path.removeLast() }
            if path == found, end < text.length, text.substring(with: NSRange(location: end, length: 1)) == " " { return nil }
            return path
        }
    }

    /// Only a path the system says is not there: one macup may not look at (privacy settings) is not gone.
    static func missing(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    static func links(_ content: String) -> [String] {
        let range = NSRange(content.startIndex..., in: content)
        return linkPattern.matches(in: content, range: range).compactMap { Range($0.range(at: 1), in: content).map { String(content[$0]) } }
    }

    static func indexChars(memory: String) -> Int { text(memory + "/MEMORY.md").count }
}
