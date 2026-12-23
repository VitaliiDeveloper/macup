import Darwin
import Foundation

/// Where a run keeps what its commands print (2.9's core.sh's $RAW) and how long a command may take.
public struct RunLog {
    public let raw: String
    public var stepSeconds: Int
    /// RUN_SECS: a longer limit for one kind of step (App Store installs).
    public var runSeconds: Int?

    public init(raw: String, stepSeconds: Int, runSeconds: Int? = nil) {
        self.raw = raw
        self.stepSeconds = stepSeconds
        self.runSeconds = runSeconds
    }

    func append(_ text: String) {
        let fd = open(raw, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o644)
        guard fd >= 0 else { return }
        Shell.writeText(text, to: fd)
        close(fd)
    }

    func append(_ data: Data) {
        let fd = open(raw, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0o644)
        guard fd >= 0 else { return }
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }

    /// `echo "$out" >>"$RAW"` after `out=$(tool)`: the bytes the tool wrote (bytes that are not UTF-8 included), its NULs and
    /// trailing newlines gone, one newline added; what echo prints instead when the output is one of its options (-n).
    func echo(_ data: Data) {
        var bytes = data.filter { $0 != 0 }
        while bytes.last == 0x0A { bytes.removeLast() }
        let text = String(decoding: bytes, as: UTF8.self), echoed = Bash.echo(text)
        append(echoed == text + "\n" ? bytes + [0x0A] : Data(echoed.utf8))
    }
}

public extension Shell {
    /// `run`: the command with its output (both streams) at the end of the report, no input, stopped after the step limit
    /// with a warning that says so.
    func run(_ argv: [String], log: RunLog, output: Output) -> Int32 {
        run(argv, log: log, output: output, beforeWarning: {})
    }

    /// `beforeWarning`: what has to stop writing to the terminal before the timeout warning (tick's step line).
    private func run(_ argv: [String], log: RunLog, output: Output, beforeWarning: () -> Void) -> Int32 {
        let secs = log.runSeconds ?? log.stepSeconds
        log.append("$ " + argv.joined(separator: " ") + "\n")
        let result = timed(secs, argv, stdin: .null, stdout: .file(log.raw), stderr: .stdout)
        // bash, which waits for the tool with its own output in the report, says what signal ended it
        if let signal = result.signal, signal != SIGINT, signal != SIGPIPE {
            log.append(String(cString: strsignal(signal)) + "\n")
        }
        let rc = result.stopped ? 124 : result.status
        beforeWarning()
        if rc == 124 {
            log.append("macup: stopped after \(secs / 60) minutes: \(argv.joined(separator: " "))\n")
            output.warn("%s: stopped after %s minutes without finishing (step_timeout_minutes in %s)",
                        argv.first ?? "", String(secs / 60), env.paths.tildify(env.conf))
        }
        return rc
    }

    /// `tick`: `run`, and on a terminal a step line that counts the time and shows the command's latest "==> " phase,
    /// so a long job does not look hung.
    func tick(_ label: String, _ argv: [String], log: RunLog, output: Output) -> Int32 {
        guard isatty(output.fd) == 1, !output.colors.cl.isEmpty else { return run(argv, log: log, output: output) }
        let descriptor = open(log.raw, O_RDONLY | O_CREAT | O_NOFOLLOW, 0o644)
        let handle = descriptor < 0 ? nil : FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        handle?.seekToEndOfFile()
        let cols = Int(Bash.substitution(capture(["tput", "cols"], seconds: probeSeconds)?.output ?? "")) ?? 80
        let width = max(10, cols - 30)
        let shown = String(String.UnicodeScalarView(label.unicodeScalars.prefix(width)))   // a wrapped line would stay behind on every redraw
        let done = DispatchSemaphore(value: 0)
        let t0 = Date()
        let ticker = Thread {
            defer { try? handle?.close() }
            var phase = TickPhase()
            repeat {
                if let handle, let contents = try? handle.readToEnd() { phase.append(contents) }
                let elapsed = Int(Date().timeIntervalSince(t0))
                let colors = output.colors
                let latest = phase.latest
                let translated = latest.isEmpty ? "" : " · " + output.i18n.translate(latest)
                output.write(colors.cl + "  " + colors.dim + "… " + shown + translated + " · " + String(elapsed / 60) + ":" + String(format: "%02d", elapsed % 60) + colors.reset)
            } while done.wait(timeout: .now() + 1) == .timedOut
        }
        ticker.start()
        return run(argv, log: log, output: output) {
            done.signal()
            while !ticker.isFinished { usleep(1000) }
        }
    }

    /// `(cd "$HOME" && …)` around the work: it runs from the home folder (a project's settings in the current folder would
    /// apply), with PWD and OLDPWD as cd leaves them; `failed` when there is no going there.
    func inHome<Result>(orElse failed: Result, _ body: () -> Result) -> Result {
        let saved = (pwd: vars["PWD"], oldpwd: vars["OLDPWD"])
        let here = open(".", O_RDONLY), herePath = FileManager.default.currentDirectoryPath
        defer {
            if here >= 0 { fchdir(here); close(here) } else { chdir(herePath) }
            vars["PWD"] = saved.pwd
            vars["OLDPWD"] = saved.oldpwd
        }
        // bash keeps the PWD it was given only when it names the folder it started in
        var given = stat(), current = stat()
        let pwdValid = saved.pwd.map { $0.hasPrefix("/") && stat($0, &given) == 0 && stat(".", &current) == 0 && given.st_dev == current.st_dev && given.st_ino == current.st_ino } ?? false
        vars["OLDPWD"] = pwdValid ? saved.pwd : herePath
        guard chdir(env.home) == 0 else { return failed }
        var parts: [Substring] = []   // cd's logical path: no "//", "." or ".."
        for part in env.home.split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        vars["PWD"] = "/" + parts.joined(separator: "/")
        return body()
    }

}

/// The latest phase from new log bytes, with the unfinished line kept for the next update.
struct TickPhase {
    private var commandLine = true
    private var prefixCount = 0
    private(set) var latest = ""
    private static let prefix = Array("==> ".utf8)

    mutating func append(_ contents: Data) {
        for byte in contents {
            if byte == 0x0A {
                commandLine = false
                prefixCount = 0
            } else if !commandLine, prefixCount >= 0 {
                if prefixCount < Self.prefix.count {
                    prefixCount = byte == Self.prefix[prefixCount] ? prefixCount + 1 : -1
                    if prefixCount == Self.prefix.count { latest = "" }
                } else if (65...90).contains(byte) || (97...122).contains(byte) {
                    latest.unicodeScalars.append(UnicodeScalar(byte))
                } else {
                    prefixCount = -1
                }
            }
        }
    }
}
