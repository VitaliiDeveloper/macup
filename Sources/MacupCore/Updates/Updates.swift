import Darwin
import Foundation

/// 2.9's updates.sh: every update.* task, in the order bash runs them, then check.macos_updates.
enum Updates {
    static func run(_ run: Run) {
        guard run.wantsUpdates else { return }
        let shell = run.shell
        run.out.beginSection(run.updates ? "Updates" : "Update status (check only, nothing installed)")
        if run.task("update.claude"), shell.have("claude") { claude(run) }
        if run.task("update.npm"), shell.have("npm"), nodeOK(run, "npm globals") { npm(run) }
        // the labels of what a check leaves to `macup update`
        var later: [String] = []
        let skillLock = run.env.home + "/.agents/.skill-lock.json"
        if run.task("update.skills"), isFile(skillLock), shell.have("npx"), nodeOK(run, "Agent skills") {
            if run.updates { skills(run, skillLock) } else { later.append(run.out.i18n.translate("Agent skills")) }
        }
        if run.task("update.brew"), shell.have("brew") { brew(run) }
        if run.task("update.mas") { appStore(run) }
        if run.task("update.apps"), shell.have("curl") { apps(run) }
        simple(run, later: &later)
        if run.task("update.grok"), shell.have("grok") { grok(run) }
        if run.task("update.agy"), shell.have("agy"), homeBin(run, "agy") { agy(run, later: &later) }
        if !later.isEmpty { run.out.info("Not checked in this mode, updated by macup update: %s", later.joined(separator: ", ")) }
        if run.task("check.macos_updates") { macOS(run) }
        // a source this run was to look up and did not (update.apps without curl) cannot say anything
        for (source, task) in zip(Run.sourceOrder, ["check.macos_updates", "update.mas", "update.apps"]) where run.updateSources[source] == nil {
            run.source(source, run.task(task) ? "unavailable" : "off")
        }
    }

    static func brew(_ run: Run) {
        let out = run.out
        var refreshFailed = false
        if run.updates {
            out.step("brew update")
            refreshFailed = run.run(["brew", "update"]) != 0
            if refreshFailed { out.err("%s: failed (see the report)", "brew update") }
        } else {
            run.shell.vars["HOMEBREW_NO_AUTO_UPDATE"] = "1"   // brew update also updates Homebrew itself and its taps
        }
        // brew outdated may legitimately take long, but a hung one is no "up to date"
        let formulaAnswer = timedOutput(run, run.log.stepSeconds, ["brew", "outdated", "--formula", "--verbose"])
        let caskAnswer = timedOutput(run, run.log.stepSeconds, ["brew", "outdated", "--cask", "--verbose"])
        guard formulaAnswer.status == 0, caskAnswer.status == 0 else { return out.warn("%s: could not check for updates", "Homebrew") }
        let formulae = formulaAnswer.text, casks = caskAnswer.text
        let formulaCount = String(Run.count(formulae)), caskCount = String(Run.count(casks))
        if Run.count(formulae) + Run.count(casks) == 0 {
            if !refreshFailed { out.ok("Homebrew: up to date") }
        } else {
            if run.updates {
                out.step("brew upgrade (formulae: %s, casks: %s)", formulaCount, caskCount)
                // a cask's installer may ask for the Mac password: the updaters that run next must not find sudo unlocked by it
                let sudoBefore = run.shell.sudoCached
                let status = run.run(["brew", "upgrade"])
                if !sudoBefore { run.shell.forgetSudo() }
                if status == 0 {
                    out.ok("Homebrew: upgraded — formulae: %s, casks: %s", formulaCount, caskCount)
                    run.doneUpdate("Homebrew: formulae: %s, casks: %s", formulaCount, caskCount)
                } else { out.err("Homebrew: upgraded with errors (see the report)") }
            } else {
                out.warn("Homebrew: outdated — formulae: %s, casks: %s", formulaCount, caskCount)
            }
            run.lines(formulae + "\n" + casks + "\n")
        }
        if !run.updates { listAge(run) }
        // in a check the casks brew upgrades anyway are already listed above; not --greedy: a :latest cask is always "outdated"
        var greedy = output(run, ["brew", "outdated", "--cask", "--greedy-auto-updates", "--quiet"], seconds: run.log.stepSeconds)
        if !run.updates {
            let listed = Set(Bash.lines(casks).map { Awk.firstField($0) }.filter { !$0.isEmpty })
            greedy = Bash.substitution(Bash.lines(greedy).filter { !listed.contains($0) }.map { $0 + "\n" }.joined())
        }
        guard !greedy.isEmpty else { return }
        out.info("Casks that update themselves: %s. Force with: brew upgrade --cask --greedy-auto-updates", joined(Bash.lines(greedy), limit: 10))
    }

    private static func listAge(_ run: Run) {
        let repository = output(run, ["brew", "--repository"]), cache = output(run, ["brew", "--cache"])
        var newest: time_t = 0
        for file in ["\(repository)/.git/FETCH_HEAD", "\(cache)/api/formula.jws.json", "\(cache)/api/cask.jws.json"] {
            var info = stat()
            if lstat(file, &info) == 0, info.st_mtimespec.tv_sec > newest { newest = info.st_mtimespec.tv_sec }
        }
        if newest > 0, time(nil) - newest > 86400 {
            run.out.info("The Homebrew package list is from %s; macup update refreshes it", Run.date("%Y-%m-%d", newest))
        }
    }

    // MARK: helpers shared by the updaters

    /// `$(tool 2>/dev/null)`.
    /// `seconds`: by default a probe's limit; a tool stopped by then printed nothing.
    static func output(_ run: Run, _ argv: [String], seconds: Int? = nil) -> String {
        Bash.substitution(run.shell.capture(argv, stdin: .inherit, seconds: seconds ?? run.probeSeconds)?.output ?? "")
    }

    /// `$(tl seconds tool… 2>/dev/null)`, or `2>&1` with `errors`: what the tool printed before it ended or was stopped,
    /// and its status (124 when stopped).
    static func timedOutput(_ run: Run, _ seconds: Int, _ argv: [String], errors: Bool = false) -> (status: Int32, text: String) {
        let answer = run.shell.timedCapture(seconds, argv, errorsToo: errors)
        return (answer.status, Bash.substitution(String(decoding: answer.data.filter { $0 != 0 }, as: UTF8.self)))   // bash 3.2's $() drops NUL bytes
    }

    /// `$(tool 2>/dev/null | awk '{print $N}')`.
    static func field(_ run: Run, _ argv: [String], _ number: Int) -> String {
        Bash.substitution(Bash.lines(run.shell.capture(argv, stdin: .inherit, seconds: run.probeSeconds)?.output ?? "").map { Awk.field($0, number) }.joined(separator: "\n"))
    }

    /// `read -r first second … rest` with the default IFS: words, then the rest of the line without its outer blanks.
    static func read(_ line: String, _ count: Int) -> [String] {
        let scalars = Array(line.unicodeScalars)
        func isBlank(_ index: Int) -> Bool { scalars[index] == " " || scalars[index] == "\t" }
        var words: [String] = [], index = 0
        func text(_ range: Range<Int>) -> String { String(String.UnicodeScalarView(scalars[range])) }
        while words.count < count {
            while index < scalars.count, isBlank(index) { index += 1 }
            var end = index
            if words.count == count - 1 {
                end = scalars.count
                while end > index, isBlank(end - 1) { end -= 1 }
            } else {
                while end < scalars.count, !isBlank(end) { end += 1 }
            }
            words.append(text(index..<end))
            index = end
        }
        return words
    }

    /// `printf '%s\n' "$list" | awk -v n="$name" '$1==n{print $2}'`: the second field of the lines that start with that name.
    static func secondField(of name: String, in list: String) -> String {
        let wanted = Awk.unescape(name)
        // awk compares as numbers when both sides look like numbers
        func same(_ field: String) -> Bool {
            Awk.isNumber(field) && Awk.isNumber(wanted) ? Awk.number(field) == Awk.number(wanted) : field.unicodeScalars.elementsEqual(wanted.unicodeScalars)
        }
        return Bash.substitution(Bash.lines(list).filter { same(Awk.firstField($0)) }.map { Awk.field($0, 2) }.joined(separator: "\n"))
    }

    /// `head -N | paste -sd, - | sed 's/,/, /g'`, and "+M" for the lines left out.
    static func joined(_ lines: [String], limit: Int) -> String {
        var shown = lines.prefix(limit).joined(separator: ",").replacingOccurrences(of: ",", with: ", ")
        let count = lines.filter { !$0.isEmpty }.count
        if count > limit { shown += " +\(count - limit)" }
        return shown
    }

    /// `[ -f path ]`.
    static func isFile(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    /// The tool's own installer put it in the home folder; a Homebrew copy is updated by brew.
    static func homeBin(_ run: Run, _ name: String) -> Bool {
        run.shell.which(name)?.hasPrefix(run.env.home + "/") ?? false
    }
}
