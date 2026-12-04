import Foundation

/// Where this macup is and who installed it (2.9's commands.sh `resolve_self`, `brew_prefix`), and what counts as a macup.
public enum SelfPath {
    /// The path this binary was started by, as 2.9's $0 was: the path the shell found in PATH, a symlink kept as
    /// a symlink (Homebrew's bin/macup, which a schedule must keep pointing at). Not resolved to the real file.
    public static func current() -> String { launchPath() }

    /// A binary in a checkout's .build is the build output, which uninstall leaves alone. The checkout's own ./macup is
    /// the 2.9 bootstrap, never this binary.
    static func isBuildOutput(_ path: String) -> Bool {
        guard let range = path.range(of: "/.build/", options: .backwards) else { return false }
        return isCheckout(String(path[..<range.lowerBound]))
    }

    /// The file this binary runs from, symlinks resolved: what self-update replaces, and what a schedule that names this
    /// binary resolves to.
    static func executable() -> String {
        let path = launchPath()
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func launchPath() -> String {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var buf = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buf, &size) == 0 else { return CommandLine.arguments[0] }
        return String(cString: buf)
    }

    static func isCheckout(_ dir: String) -> Bool {
        Files.isRegular(dir + "/build.sh") && Files.isRegular(dir + "/Package.swift")
    }

    /// `brew_prefix`: the Homebrew prefix that installed the macup at this path; "" for any other install.
    static func brewPrefix(_ path: String) -> String {
        if let range = path.range(of: "/Cellar/macup/") { return String(path[..<range.lowerBound]) }
        if path.hasSuffix("/opt/macup/bin/macup") { return String(path.dropLast("/opt/macup/bin/macup".count)) }
        guard let link = try? FileManager.default.destinationOfSymbolicLink(atPath: path), link.contains("/Cellar/macup/"),
              let resolved = realpath(dirname(path) + "/..", nil) else { return "" }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Started through Homebrew's link or from its Cellar, also behind another link of the user's.
    static func isHomebrew() -> Bool {
        !brewPrefix(current()).isEmpty || !brewPrefix(executable()).isEmpty
    }

    /// Inside a bundle's Contents: the app that bundles this engine pins its version and replaces it itself.
    static func isInsideApp(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return zip(parts, parts.dropFirst()).contains { $0.count > 4 && $0.hasSuffix(".app") && $1 == "Contents" }
    }

    static func dirname(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "." }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    /// A file macup made: a 2.9 copy has a line that starts with MACUP_VERSION=, and so does a 3.0 binary through
    /// `Env.marker`, which 2.9's own uninstall and install.sh match too.
    static func isMacup(_ path: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: path) else { return false }
        let marker = Data("MACUP_VERSION=".utf8)
        if data.starts(with: marker) { return true }
        return data.range(of: Data([0x0A]) + marker) != nil
    }
}
