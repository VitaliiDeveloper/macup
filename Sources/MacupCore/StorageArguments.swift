public enum StorageCommand: Equatable {
    case scan(String, changes: Bool)
    case duplicates(String)
    case apps
    case review(String, files: [String])
    case reviewApp(String, related: [String])
    case trash([String])
}

extension Arguments {
    private static let commandWords: Set<String> = ["all", "run", "update", "clean", "check", "deep", "apps", "self-update", "selfupdate", "upgrade",
        "uninstall", "schedule", "config", "lang", "language", "reports", "history", "last", "tasks",
        "help", "version", "storage", "scan", "duplicates", "review", "review-app", "trash"]

    // Legacy options consume the next word verbatim. Keep extra command words out of legacy dispatch and diagnostics.
    public static func isStorageRequest(_ argv: [String]) -> Bool {
        guard argv.contains("storage") else { return false }
        var words = argv[...]
        while let word = words.popFirst() {
            switch word {
            case "--skip", "--only", "--enable", "--level", "--lang", "--pick", "--exclude-dir": _ = words.popFirst()
            case "check", "deep", "clean", "update", "all", "run": break
            case "--last", "--history", "--reports", "--tasks", "--config", "--help", "-h", "--version", "-v": return true
            default:
                if commandWords.contains(word) { return true }
                if ["--token", "--related", "--file", "--changes"].contains(word.prefix { $0 != "=" }) { return true }
            }
        }
        return false
    }

    static func parseStorage(_ argv: [String]) throws -> Arguments {
        var result = Arguments()
        var words = argv[...]
        var invalid: Failure { .badStorage(result.lang) }

        func next() throws -> String? {
            while let word = words.popFirst() {
                switch word {
                case "--json": result.json = true
                case "--no-color": result.noColor = true
                case _ where word == "--lang" || word.hasPrefix("--lang="):
                    let value = word == "--lang" ? words.popFirst() : String(word.dropFirst("--lang=".count))
                    guard let value, let lang = Lang.option(value) else { throw invalid }
                    result.lang = lang
                default: return word
                }
            }
            return nil
        }

        func token(_ value: String) throws -> String {
            // Opaque tokens are authenticated per item. A command in a token slot is a syntax error for the whole batch.
            guard !value.isEmpty, !value.hasPrefix("-"), !value.utf8.contains(0),
                  !commandWords.contains(value)
            else { throw invalid }
            return value
        }

        guard try next() == "storage", let command = try next() else { throw invalid }
        if command == "apps" {
            guard try next() == nil else { throw invalid }
            result.storage = .apps
        } else if command == "trash" {
            guard let first = try next() else { throw invalid }
            var tokens = [try token(first)]
            while let option = try next() {
                guard option == "--token", let value = words.popFirst() else { throw invalid }
                tokens.append(try token(value))
            }
            guard Set(tokens).count == tokens.count else { throw invalid }
            result.storage = .trash(tokens)
        } else {
            guard let root = try next(), root.hasPrefix("/"), !root.utf8.contains(0),
                  !root.utf8.split(separator: UInt8(ascii: "/")).contains(where: { $0.elementsEqual("..".utf8) || $0.elementsEqual(".".utf8) })
            else { throw invalid }
            var paths = [String]()
            var changes = false
            while let option = try next() {
                switch (command, option) {
                case ("scan", "--changes") where !changes: changes = true
                case ("scan", "--exclude-dir"), ("duplicates", "--exclude-dir"), ("review", "--exclude-dir"):
                    guard let path = words.popFirst(), path.hasPrefix("/") else { throw invalid }
                    result.excludedDirectories.append(path)
                case ("review", "--file"), ("review-app", "--related"):
                    guard let path = words.popFirst(), ReviewedTrash.Directory.valid(path) else { throw invalid }
                    paths.append(path)
                default: throw invalid
                }
            }
            switch command {
            case "scan": result.storage = .scan(root, changes: changes)
            case "duplicates": result.storage = .duplicates(root)
            case "review":
                guard ReviewedTrash.Directory.valid(root), !paths.isEmpty else { throw invalid }
                result.storage = .review(root, files: paths)
            case "review-app":
                guard ReviewedTrash.Directory.valid(root), paths.count <= 2, Set(paths + [root]).count == paths.count + 1 else { throw invalid }
                result.storage = .reviewApp(root, related: paths)
            default: throw invalid
            }
        }
        return result
    }
}
