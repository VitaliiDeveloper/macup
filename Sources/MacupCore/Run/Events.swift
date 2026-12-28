import Darwin
import Foundation

/// `--events` (docs/events.md): one JSON object per line on the run's own standard output while it goes. The last
/// line (`result`, `stopped` or `refused`) is written once, and nothing after it.
public final class Events {
    let fd: Int32
    public private(set) var ended = false

    public init(fd: Int32) { self.fd = fd }

    public func send(_ line: String) {
        guard !ended else { return }
        write(line)
    }

    /// False when the run already has its last line.
    @discardableResult public func end(_ line: String) -> Bool {
        guard !ended else { return false }
        ended = true
        write(line)
        return true
    }

    private func write(_ line: String) {
        var rest = Data((line + "\n").utf8)
        while !rest.isEmpty {
            let written = rest.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if written < 0 {
                if errno == EINTR { continue }
                if errno == EPIPE { Interrupt.pipeClosed() }
                return
            }
            rest.removeFirst(written)
        }
    }

    func stopped(freeKB: Int64, outcomes: String) {
        end("{\"event\":\"stopped\",\"free_kb\":\(freeKB),\"outcomes\":\(outcomes)}")
    }

    /// The only line of a refused run: busy (with the run that holds the lock), sudo, unknown_task or no_temp.
    public static func refused(code: String, message: String, pid: String?, holder: RunLock.About?) -> String {
        var line = "{\"event\":\"refused\",\"code\":\"\(code)\",\"message\":\"\(JSON.text(message))\""
        if let pid {
            let about = holder ?? RunLock.About(mode: "", by: "", started: "")
            let number = Int(pid.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            line += ",\"run\":{\"pid\":\(number),\"mode\":\"\(JSON.text(about.mode))\",\"by\":\"\(JSON.text(about.by))\",\"started\":\"\(JSON.text(about.started))\"}"
        }
        return line + "}"
    }
}
