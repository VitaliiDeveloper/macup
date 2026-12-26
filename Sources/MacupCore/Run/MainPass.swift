import Darwin
import Foundation

public enum MainPass {
    public static func run(_ arguments: Arguments, env: Env, translations: String) -> Never {
        let shell = Shell(env: env)
        var active: Run?
        Interrupt.install({
            if let active { interrupted(active) }
            if arguments.events { Events(fd: 1).stopped(freeKB: 0, outcomes: "[]") }
            exit(130)
        }, pipeClosed: { active?.end(141); exit(141) }, shell: shell)
        if arguments.dry { Interrupt.stopToolsOnSignal(true) }
        let exclusions: ScanExclusions?
        if arguments.excludedDirectories.isEmpty {
            exclusions = nil
        } else {
            do { exclusions = try ScanExclusions(paths: arguments.excludedDirectories) }
            catch {
                Interrupt.check()
                exit(OneOff.rejected(.badExclusion(arguments.lang), env: env, translations: translations, events: arguments.events))
            }
            Schedule.repair(env, translations: translations)
        }
        let started = Date()
        env.apply()
        let config = Config(env: env)
        var lang = Lang.initial(env: env, config: config, shell: shell)   // 2.9's core.sh reads it before the options
        if let chosen = arguments.lang { lang = chosen }
        var colors = Colors.initial(env: env)
        if arguments.noColor { colors = .off }
        let i18n = I18n(lang: lang, translationsJSON: translations)
        let out = Output(i18n: i18n, colors: colors)
        // with --events a run that never begins says why as its only line, in place of the text
        func refuse(_ code: String, _ message: String, status: Int32, pid: String? = nil, holder: RunLock.About? = nil) -> Never {
            Interrupt.check()
            if arguments.events { Events(fd: 1).end(Events.refused(code: code, message: message, pid: pid, holder: holder)) } else { out.write(message + "\n") }
            exit(status)
        }
        if env.underSudo {
            // under sudo the config, the reports and the history would become root's, and the next plain run could not write them
            refuse("sudo", i18n.translate("macup does not need sudo: run it as yourself."), status: 1)
        }
        var settings = Settings(config: config, env: env, cliSkip: arguments.cliSkip, cliOnly: arguments.cliOnly, cliEnable: arguments.cliEnable, cliLevel: arguments.level)
        if arguments.apps { settings.skip = "" }   // asked for by name: `skip = update.apps` is about the other runs
        // a mistyped id used to match nothing without a word: `--only chek.disk` ran no task and said all was fine
        let unknown = Tasks.unknown("\(settings.only),\(arguments.cliSkip),\(arguments.cliEnable)")
        if !unknown.isEmpty { refuse("unknown_task", i18n.format("Unknown task: %s (see every id with: macup tasks)", args: [unknown]), status: 2) }
        func nospace(_ text: String) -> String { String(text.unicodeScalars.filter { $0 != " " }) }
        let unknownInConfig = Tasks.unknown("\(nospace(config.value("skip", ""))),\(nospace(config.value("enable", "")))")
        let fm = FileManager.default
        try? fm.createDirectory(atPath: env.logDir, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: env.stateDir, withIntermediateDirectories: true)
        let lock: RunLock
        switch RunLock.acquire(stateDir: env.stateDir, about: RunLock.About(mode: Run.mode(arguments), by: env.by, started: Run.date("%Y-%m-%d %H:%M"))) {
        case .acquired(let held): lock = held
        case .busy(let other):
            refuse("busy", i18n.format("macup is already running (pid %s). If it is not, remove %s", args: [other, env.paths.tildify(env.stateDir + "/lock")]),
                   status: 1, pid: other, holder: RunLock.About.read(env.stateDir + "/lock"))
        }
        // Once acquired, defer cancellation until the lock is released or the run owns it.
        Interrupt.hold()
        Tidy.run(env: env, settings: settings, shell: shell)
        guard let report = Report.create(env: env) else {
            lock.release()
            Interrupt.release()
            let message = "macup: cannot write a temporary file in \(env.tmpDir)"
            if arguments.events { refuse("no_temp", message, status: 1) }
            Shell.writeText(message + "\n", to: 2)
            exit(1)
        }
        let previous = Bash.regularFileContents(env.history).map { Bash.substitution(String(decoding: Tidy.lastLines($0, 1), as: UTF8.self)) } ?? ""
        let run = Run(env: env, arguments: arguments, settings: settings, shell: shell, out: out, report: report, lock: lock, started: started, previous: previous)
        active = run
        out.body = FileHandle(forWritingAtPath: report.body)
        if arguments.json { out.colors = .off; out.json = true }
        // --quiet: only the summary is printed (--json: only the JSON); everything is still in the report
        if arguments.quiet { run.quietDescriptor = quiet() }
        if arguments.events {
            // its own descriptor: the summary gives the saved stdout back to fd 1 and closes it
            run.events = Events(fd: dup(run.quietDescriptor ?? 1))
        }
        if arguments.events || arguments.apps { run.parts = run.plannedParts() }
        run.startEvent()
        Interrupt.release()

        let colorsNow = out.colors
        let note = arguments.dry ? " · " + i18n.translate("review cleanup items before choosing") : ""
        out.write("\(colorsNow.bold)macup \(Env.version)\(colorsNow.reset) · \(run.mode)\(note)\n")
        if !unknownInConfig.isEmpty {
            out.warn("Unknown task in %s: %s (see every id with: macup tasks)", env.paths.tildify(env.conf), unknownInConfig)
        }

        run.inPart("mac") {
            Checks.system(run)
            Tools.crashHealth(run)
        }
        run.inPart("protection") { Checks.security(run) }
        run.inPart("updates") { Updates.run(run) }
        Tools.run(run)
        run.inPart("cleanup") {
            Cleanup.run(run)
            Checks.sizes(run)
            Leftovers.startup(run)
            Checks.deep(run, exclusions: exclusions)
        }
        Pick.afterCheck(run)
        Summary.write(run)
    }

    private static func quiet() -> Int32 {
        let saved = dup(1)
        let null = open("/dev/null", O_WRONLY)
        dup2(null, 1)
        close(null)
        return saved
    }

    static func interrupted(_ run: Run) -> Never {
        if !run.reportDone {
            let i18n = run.out.i18n
            var text = "# " + i18n.format("macup report — %s", args: [Run.date("%Y-%m-%d %H:%M")]) + "\n\n"
            text += i18n.format("Mode: %s · macup %s · took %s", args: [run.mode, Env.version, Run.duration(run.seconds)]) + "\n\n"
            text += "**" + i18n.translate("Interrupted: this report is incomplete.") + "**\n\n"
            run.writeReport(text, sayingSedErrors: false)
        }
        let colors = run.out.colors
        let message = run.reportDone ? "Interrupted. Report: %s" : "Couldn't write %s"
        Shell.writeText("\n\(colors.yellow)\(run.out.i18n.format(message, args: [run.env.paths.tildify(run.report.path)]))\(colors.reset)\n", to: 2)
        if let events = run.events, !events.ended {
            events.stopped(freeKB: Summary.freeKB(run), outcomes: Cleanup.outcomesJSON(run, full: true))
        }
        run.end(130)
    }
}

extension Run {
    func writeReport(_ header: String, sayingSedErrors: Bool) {
        guard out.body != nil, !out.bodyWriteFailed, let body = FileManager.default.contents(atPath: report.body) else { return }
        let contents = Data(header.utf8) + body + Summary.rawSection(self, sayingSedErrors: sayingSedErrors)
        let descriptor = open(report.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { return }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: contents)
            try handle.close()
            reportDone = true
        } catch {
            unlink(report.path)
        }
    }

    func end(_ status: Int32) -> Never {
        measure.stop()
        try? out.body?.close()
        for file in [report.body, report.raw] { unlink(file) }
        let folder = (report.body as NSString).deletingLastPathComponent, prefix = (report.body as NSString).lastPathComponent + ".du."
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasPrefix(prefix) { unlink("\(folder)/\(name)") }
        sudo.stop()
        lock.release()
        exit(status)
    }
}
