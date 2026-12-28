import Darwin
import Foundation

/// Like bash's trap, the run reacts only after the tool in the foreground has returned.
public enum Interrupt {
    public static let signals = [SIGINT, SIGTERM, SIGHUP]
    private static let noted = ManagedFlag(), piped = ManagedFlag()
    private static var sources: [DispatchSourceSignal] = []
    private static var action: (() -> Never)?
    private static var pipeAction: (() -> Never)?
    private static var holding = 0
    private static let toolsLock = NSLock()
    /// The tools the run started and has not reaped yet, with their start times.
    private static var tools: [pid_t: UInt64] = [:]
    private static var stopsTools = false
    /// The run's PATH and environment as they were at install: the main thread changes the run's own while a stop reads this.
    private static var stopper: Shell?
    /// The stops a signal started: the run ends only after them, else a tool's child that ignores SIGTERM never gets its SIGKILL.
    private static let stopping = DispatchGroup()

    /// `pipeClosed`: what ends the run when its output has no reader any more (`macup check | head -1`).
    public static func install(_ handler: @escaping () -> Never, pipeClosed: (() -> Never)? = nil, shell: Shell) {
        action = handler
        // like bash, a signal ignored when macup started (nohup, a background job) stays ignored, for its tools too
        let handled = (signals + (pipeClosed == nil ? [] : [SIGPIPE])).filter { number in
            var current = sigaction()
            return sigaction(number, nil, &current) == 0
                && unsafeBitCast(current.__sigaction_u.__sa_handler, to: Int.self) != unsafeBitCast(SIG_IGN, to: Int.self)
        }
        shell.signalsToReset = handled
        let copy = Shell(env: shell.env)
        copy.vars = shell.vars
        stopper = copy
        for number in handled {
            signal(number, SIG_IGN)   // a dispatch source only sees a signal that does not kill the process first
            if number == SIGPIPE {
                pipeAction = pipeClosed   // the write fails with EPIPE instead, and Output.write says so
                continue
            }
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler {
                // entered before the flag: a check() that sees the signal also waits for the stop it starts
                stopping.enter()
                noted.set()
                stopTools()
                stopping.leave()
            }
            source.resume()
            sources.append(source)
        }
    }

    /// A write to the run's output found no reader.
    static func pipeClosed() {
        piped.set()
        check()
    }

    /// Until `release`, a signal waits: the step that is going ends first (an item of a clean with --events).
    static func hold() { holding += 1 }

    static func release() {
        holding -= 1
        check()
    }

    /// The run has said everything: a signal from now on changes nothing.
    static func disarm() { action = nil }

    /// Stop read-only tools and their children on a signal. Return the previous setting so a repair can restore it.
    @discardableResult
    static func stopToolsOnSignal(_ on: Bool) -> Bool {
        toolsLock.lock()
        let previous = stopsTools
        stopsTools = on
        toolsLock.unlock()
        return previous
    }

    /// Shell.spawn: a tool of the run (the main thread's; `ps` for stopTools runs on another one).
    static func started(_ pid: pid_t) {
        guard Thread.isMainThread, let start = Shell.startTime(pid) else { return }
        toolsLock.lock()
        tools[pid] = start
        let late = stopsTools && noted.isSet
        toolsLock.unlock()
        if late { stopTools() }
    }

    static func reaped(_ pid: pid_t) {
        toolsLock.lock()
        tools[pid] = nil
        toolsLock.unlock()
    }

    private static func stopTools() {
        stopping.enter()
        toolsLock.lock()
        let running = stopsTools ? tools : [:]
        toolsLock.unlock()
        guard !running.isEmpty, let stopper else { return stopping.leave() }
        Thread {
            stopper.stop(running.keys.flatMap { stopper.descendants(of: $0) }, known: running)
            stopping.leave()
        }.start()
    }

    static func check() {
        guard Thread.isMainThread, holding == 0 else { return }
        if piped.isSet, let handler = pipeAction {
            pipeAction = nil
            action = nil
            stopToolsOnSignal(false)
            stopping.wait()
            handler()
        }
        guard noted.isSet, let handler = action else { return }
        action = nil
        stopToolsOnSignal(false)   // what the handler runs (df for stopped) must run to its end
        stopping.wait()
        handler()
    }
}
