import class AppKit.NSWorkspace
import CryptoKit
import Darwin
import Foundation

enum Docs {
    static func open(_ context: OneOff.Context, guide: String) -> Int32 {
        let site = "https://macup.pages.dev/"
        let response = context.shell.capture(["curl", "-q", "-fsL", "--proto-redir", "=https", "--max-redirs", "3",
                                              "--max-time", "2", "--max-filesize", "262144", site])
        var launcher = ["open"]
        let target: String
        if response.status == 0, response.output.contains("rel=\"canonical\" href=\"\(site)") {
            target = site
        } else {
            do {
                target = try localGuide(guide, env: context.env)
                // The default app for .html files can be a text editor.
                if let url = URL(string: site), let browser = NSWorkspace.shared.urlForApplication(toOpen: url) {
                    launcher += ["-a", browser.path]
                }
                context.out.write(context.i18n.translate("Opening the offline guide bundled with macup.") + "\n")
            } catch {
                Shell.writeText(context.i18n.translate("Cannot open the offline guide. Run macup help for commands.") + "\n" + site + "\n", to: 2)
                return 1
            }
        }
        let status = OneOff.runTool(launcher + [target], context.shell)
        if status != 0 { Shell.writeText(target + "\n", to: 2) }
        return status
    }

    static func localGuide(_ guide: String, env: Env) throws -> String {
        guard let compressed = Data(base64Encoded: guide) else { throw CocoaError(.fileReadCorruptFile) }
        let archive = try (compressed as NSData).decompressed(using: .zlib)
        let files = try PropertyListDecoder().decode([String: Data].self, from: archive as Data)
        guard files["index.html"] != nil else { throw CocoaError(.fileReadCorruptFile) }

        guard let physicalHome = realpath(env.home, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(physicalHome) }
        let home = String(cString: physicalHome)
        guard home != "/" else { throw CocoaError(.fileWriteNoPermission) }
        let identifier = SHA256.hash(data: compressed).prefix(8).map { String(format: "%02x", $0) }.joined()
        let directory = env.cacheDir + "/guide-\(identifier)"
        for (name, contents) in files {
            let path = directory + "/" + name
            let parent = home + SelfPath.dirname(path).dropFirst(env.home.count)
            let folder = try ReviewedTrash.Directory(parent, creatingBelow: home)
            try store(contents, named: SafePaths.lastName(path), in: folder)
        }
        return directory + "/index.html"
    }

    private static func store(_ contents: Data, named name: String, in folder: ReviewedTrash.Directory) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.utf8.contains(0) else { throw CocoaError(.fileReadCorruptFile) }
        let directory = folder.descriptor
        if let existing = folder.stamp(name) {
            guard existing.mode & S_IFMT == S_IFREG else { throw CocoaError(.fileWriteNoPermission) }
            let file = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            if file >= 0 {
                let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
                if try handle.read(upToCount: contents.count + 1) == contents { return }
            }
        }
        let temporary = UUID().uuidString
        let descriptor = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { unlinkat(directory, temporary, 0) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: contents)
        try handle.close()
        guard renameat(directory, temporary, directory, name) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
