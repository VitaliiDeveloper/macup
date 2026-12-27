import CryptoKit
import Darwin
import Foundation

struct ReviewedTrash {
    let env: Env
    var writeKey: (Int32, UnsafeRawPointer?, Int) -> Int = Darwin.write
    var rename: (Int32, String, Int32, String) -> Int32 = { source, name, target, targetName in
        renameatx_np(source, name, target, targetName, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY))
    }

    struct Selection: Encodable {
        let path: String
        let token: String
        let identity: Identity

        private enum CodingKeys: CodingKey { case path, token }
    }

    struct Outcome: Encodable {
        let path: String
        let result: String
        var destination: String?
        var reason: String?
    }

    enum Failure: String, Error {
        case invalidPath = "invalid_path", outsideScope = "outside_scope", excluded, unavailable, unsupported
        case trashUnavailable = "trash_unavailable", keyUnavailable = "key_unavailable", invalidToken = "invalid_token"
        case tokenTooLarge = "token_too_large"
        case appRefused = "app_refused", changed, collision, moveFailed = "move_failed", recoveryRequired = "recovery_required"
    }

    struct AppItem {
        let scope: String
        let app: String
        let originalPath: String
        let currentPath: String
    }

    /// Check eligibility at the original paths and return stable ownership and content evidence from currentPath.
    typealias AppValidator = (AppItem) throws -> String

    private struct Request: Codable {
        let scope: String
        let path: String
        let exclusions: [String]
        let app: String?

        func evidence(_ validate: AppValidator?, at currentPath: String) throws -> String? {
            guard let app else { return nil }
            guard Directory.valid(app), Bash.ends(app, ".app"), let validate else { throw Failure.appRefused }
            let item = AppItem(scope: scope, app: app, originalPath: path, currentPath: currentPath)
            let evidence = try validate(item)
            guard !evidence.isEmpty else { throw Failure.appRefused }
            return evidence
        }
    }

    private struct Boundaries: Codable, Equatable {
        let parent: [Identity]
        let trash: [Identity]
        let exclusions: [[Identity]]
    }

    private struct Ticket: Codable {
        let request: Request
        let boundaries: Boundaries
        let item: Stamp
        let evidence: String?

        func accepts(_ validate: AppValidator?, at path: String) -> Bool {
            guard request.app != nil else { return true }
            guard let evidence, let fresh = try? request.evidence(validate, at: path) else { return false }
            return fresh.utf8.elementsEqual(evidence.utf8)
        }
    }

    private struct Locations {
        let parent: Directory
        let trash: Directory
        let boundaries: Boundaries

        init(_ request: Request, home: String) throws {
            let scope = request.scope
            guard Directory.valid(scope), Directory.valid(request.path) else { throw Failure.invalidPath }
            guard Bash.starts(request.path, scope == "/" ? "/" : scope + "/"), request.path != "/" else { throw Failure.outsideScope }
            if request.app == nil {
                let path = request.path.lowercased()
                if Bash.ends(path, ".icloud") || Bash.holds(path, ".icloud/") { throw Failure.unsupported }
            }
            let folder = Measure.parent(request.path)
            let parent = try Directory(folder.isEmpty ? "/" : folder, personal: request.app == nil)
            self.parent = parent
            guard let trash = try? Directory(home + "/.Trash"), trash.info.st_uid == getuid(),
                  trash.info.st_mode & 0o022 == 0, faccessat(trash.descriptor, ".", W_OK | X_OK, 0) == 0
            else { throw Failure.trashUnavailable }
            self.trash = trash
            var volume = statfs()
            guard fstatfs(trash.descriptor, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0,
                  trash.chain.dropLast().last?.device == trash.info.st_dev,
                  parent.chain.dropFirst(scope.utf8.split(separator: UInt8(ascii: "/")).count).allSatisfy({ $0.device == trash.info.st_dev })
            else { throw Failure.unsupported }
            guard !parent.chain.contains(trash.identity) else { throw Failure.excluded }
            let exclusions = try request.exclusions.map { path in
                let excluded = try Directory(path)
                guard !parent.chain.contains(excluded.identity) else { throw Failure.excluded }
                return excluded.chain
            }
            boundaries = Boundaries(parent: parent.chain, trash: trash.chain, exclusions: exclusions)
        }

        func inspect(_ request: Request, state: Directory) throws -> Watch {
            let name = SafePaths.lastName(request.path)
            guard let item = parent.stamp(name) else { throw Failure.unavailable }
            let directory = item.mode & S_IFMT == S_IFDIR
            guard (directory && request.app != nil) || (item.mode & S_IFMT == S_IFREG && item.links == 1),
                  item.owner == getuid(), item.flags & UInt32(SF_DATALESS) == 0, item.identity.device == trash.info.st_dev,
                  !parent.chain.contains(state.identity), !state.chain.contains(item.identity), !trash.chain.contains(item.identity)
            else { throw Failure.unsupported }
            let watch = try Watch(parent: parent, name: name, expected: item)
            guard watch.exactPath(name) != nil else { throw Failure.changed }
            return watch
        }
    }

    func review(scope: String, path: String, exclusions: [String] = []) throws -> Selection {
        try issue(Request(scope: scope, path: path, exclusions: exclusions, app: nil), validate: nil)
    }

    func reviewApp(scope: String, path: String, app: String, validate: @escaping AppValidator) throws -> Selection {
        try issue(Request(scope: scope, path: path, exclusions: [], app: app), validate: validate)
    }

    private func issue(_ request: Request, validate: AppValidator?) throws -> Selection {
        let locations = try Locations(request, home: env.home)
        let state = try Directory(env.stateDir, creatingBelow: env.home)
        let watch = try locations.inspect(request, state: state)
        let ticket = Ticket(request: request, boundaries: locations.boundaries, item: watch.item,
                            evidence: try request.evidence(validate, at: request.path))
        let sealed = try AES.GCM.seal(JSONEncoder().encode(ticket), using: key(state, create: true), authenticating: Data(env.home.utf8))
        guard let data = sealed.combined else { throw Failure.keyUnavailable }
        let token = data.base64EncodedString()
        // Reserve half the exec budget for the environment and other arguments.
        guard token.utf8.count <= sysconf(_SC_ARG_MAX) / 2 else { throw Failure.tokenTooLarge }
        return Selection(path: request.path, token: token, identity: watch.item.identity)
    }

    func consume(_ token: String, validateApp: AppValidator? = nil) -> Outcome {
        var path = ""
        do {
            guard let data = Data(base64Encoded: token), data.base64EncodedString() == token else { throw Failure.invalidToken }
            let state = try Directory(env.stateDir)
            let plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key(state, create: false), authenticating: Data(env.home.utf8))
            let ticket = try JSONDecoder().decode(Ticket.self, from: plaintext)
            let request = ticket.request
            path = request.path
            let locations = try Locations(request, home: env.home)
            guard locations.boundaries == ticket.boundaries else { throw Failure.changed }
            let watch = try locations.inspect(request, state: state)
            guard watch.item == ticket.item else { throw Failure.changed }
            guard ticket.accepts(validateApp, at: path) else { throw Failure.appRefused }
            return try move(ticket, in: locations, watch: watch, validateApp: validateApp)
        } catch {
            let failure = error as? Failure ?? .invalidToken
            return Outcome(path: path, result: failure == .moveFailed ? "failed" : "refused", reason: failure.rawValue)
        }
    }

    private func trashName(_ name: String, in trash: Directory, for ticket: Ticket) throws -> String {
        let scalars = name.unicodeScalars
        var split = scalars.endIndex
        if let dot = scalars.lastIndex(of: "."),
           ticket.request.app == ticket.request.path ||
           (ticket.item.mode & S_IFMT == S_IFREG && dot != scalars.startIndex && scalars.index(after: dot) != scalars.endIndex) {
            split = dot
        }
        let stem = String(scalars[..<split]), suffix = String(scalars[split...])
        let prefixLength = (env.home + "/.Trash/").utf8.count
        for number in 1...10_000 {
            let candidate = number == 1 ? name : "\(stem) \(number)\(suffix)"
            guard prefixLength + candidate.utf8.count < MAXPATHLEN else { throw Failure.trashUnavailable }
            if trash.stamp(candidate) != nil { continue }
            guard errno == ENOENT else { throw Failure.trashUnavailable }
            return candidate
        }
        throw Failure.collision
    }

    private func move(_ ticket: Ticket, in locations: Locations, watch: Watch, validateApp: AppValidator?) throws -> Outcome {
        let parent = locations.parent, trash = locations.trash
        let path = ticket.request.path, name = SafePaths.lastName(path)
        func stillBound() -> Bool {
            (try? Locations(ticket.request, home: env.home).boundaries) == ticket.boundaries
        }
        func recoveryRequired() -> Outcome {
            Outcome(path: path, result: "failed", destination: watch.path, reason: Failure.recoveryRequired.rawValue)
        }
        func restore(_ directory: Directory, _ currentName: String, _ failure: Failure) throws -> Outcome {
            guard directory.stamp(currentName)?.identity == ticket.item.identity,
                  rename(directory.descriptor, currentName, parent.descriptor, name) == 0,
                  parent.stamp(name)?.identity == ticket.item.identity else { return recoveryRequired() }
            throw failure
        }

        Interrupt.check()
        let targetName = try trashName(name, in: trash, for: ticket)
        guard stillBound() else { throw Failure.changed }
        let recovery = "macup-recovery-" + UUID().uuidString
        guard path.utf8.count + 1 + recovery.utf8.count < MAXPATHLEN else { throw Failure.invalidPath }
        // A validator can run a tool that checks for signals while the item is in staging.
        Interrupt.hold()
        defer { Interrupt.release() }
        let stage = try Directory(recovery: recovery, in: parent)
        defer {
            if stage.vacant(name), parent.stamp(recovery)?.identity == stage.identity {
                _ = unlinkat(parent.descriptor, recovery, AT_REMOVEDIR)
            }
        }
        func verify(_ directory: Directory, _ currentName: String) -> Failure? {
            func captured() -> Bool {
                stillBound() && parent.vacant(name) && parent.stamp(recovery)?.identity == stage.identity &&
                    ticket.item.matchesMove(directory.stamp(currentName)) && watch.unchanged
            }
            guard captured(), let current = watch.exactPath(currentName) else { return .changed }
            if ticket.request.app != nil {
                guard ticket.accepts(validateApp, at: current) else { return .appRefused }
                guard captured(), watch.exactPath(currentName)?.utf8.elementsEqual(current.utf8) == true else { return .changed }
            }
            return nil
        }
        guard parent.stamp(recovery)?.identity == stage.identity, parent.stamp(name) == ticket.item,
              watch.exactPath(name) != nil, watch.unchanged else { throw Failure.changed }
        // Darwin cannot condition a rename on an inode. Check the captured entry in private before it can enter Trash.
        guard rename(parent.descriptor, name, stage.descriptor, name) == 0 else {
            guard parent.stamp(name)?.identity == ticket.item.identity else { return recoveryRequired() }
            throw Failure.moveFailed
        }
        if let failure = verify(stage, name) { return try restore(stage, name, failure) }
        guard rename(stage.descriptor, name, trash.descriptor, targetName) == 0 else {
            return try restore(stage, name, errno == EEXIST ? .collision : .moveFailed)
        }
        if let failure = verify(trash, targetName) { return try restore(trash, targetName, failure) }
        return Outcome(path: path, result: "trashed", destination: env.home + "/.Trash/" + targetName)
    }

    private func key(_ state: Directory, create: Bool) throws -> SymmetricKey {
        guard state.info.st_uid == getuid(), state.info.st_mode & 0o022 == 0 else { throw Failure.keyUnavailable }
        let name = "review-v1.key"
        let flags = O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK
        if create && state.vacant(name) {
            let temporary = name + "." + UUID().uuidString
            let directory = state.descriptor
            let file = openat(directory, temporary, flags | O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard file >= 0 else { throw Failure.keyUnavailable }
            let key = SymmetricKey(size: .bits256)
            let written = key.withUnsafeBytes { writeKey(file, $0.baseAddress, $0.count) }
            var info = stat()
            let valid = fstat(file, &info) == 0 && info.st_uid == getuid() && info.st_mode == S_IFREG | 0o600
                && info.st_nlink == 1 && written == 32 && info.st_size == 32 && fsync(file) == 0
            let closed = close(file) == 0
            var published = false
            defer {
                if !published, state.stamp(temporary)?.identity == Identity(info) { unlinkat(directory, temporary, 0) }
            }
            guard valid, closed, let current = try? Directory(env.stateDir), current.chain == state.chain,
                  current.info.st_mode == state.info.st_mode, current.info.st_uid == state.info.st_uid,
                  state.stamp(temporary) == Stamp(info) else { throw Failure.keyUnavailable }
            published = renameatx_np(directory, temporary, directory, name, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0
            // Another first review may have published its key while ours was being written.
            guard published || errno == EEXIST else { throw Failure.keyUnavailable }
        }
        let file = openat(state.descriptor, name, flags | O_RDONLY)
        guard file >= 0 else { throw Failure.keyUnavailable }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_uid == getuid(), info.st_mode & (S_IFMT | 0o077) == S_IFREG,
              info.st_nlink == 1, info.st_size == 32, info.st_flags & UInt32(SF_DATALESS) == 0 else { throw Failure.keyUnavailable }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard read(file, &bytes, 32) == 32 else { throw Failure.keyUnavailable }
        return SymmetricKey(data: bytes)
    }
}
