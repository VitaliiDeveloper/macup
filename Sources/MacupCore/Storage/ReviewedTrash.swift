import CryptoKit
import Darwin
import Foundation

struct ReviewedTrash {
    let env: Env
    var rename: (Int32, String, Int32) -> Int32 = { source, name, target in
        renameatx_np(source, name, target, name, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY))
    }

    struct Selection: Encodable {
        let path: String
        let token: String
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
        case appRefused = "app_refused", changed, collision, moveFailed = "move_failed", recoveryRequired = "recovery_required"
    }

    /// Return stable, nonempty ownership evidence only while this exact app and item are safe to remove.
    typealias AppValidator = (_ app: String, _ path: String) throws -> String

    private struct Request: Codable {
        let scope: String
        let path: String
        let exclusions: [String]
        let app: String?

        func evidence(_ validate: AppValidator?) throws -> String? {
            guard let app else { return nil }
            guard Directory.valid(app), Bash.ends(app, ".app"), let validate,
                  let evidence = try? validate(app, path), !evidence.isEmpty else { throw Failure.appRefused }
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
    }

    private struct Locations {
        let parent: Directory
        let trash: Directory
        let boundaries: Boundaries

        init(_ request: Request, home: String) throws {
            let scope = request.scope
            guard Directory.valid(scope), Directory.valid(request.path) else { throw Failure.invalidPath }
            guard Bash.starts(request.path, scope == "/" ? "/" : scope + "/"), request.path != "/" else { throw Failure.outsideScope }
            let folder = Measure.parent(request.path)
            let parent = try Directory(folder.isEmpty ? "/" : folder)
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

        func inspect(_ request: Request, state: Directory) throws -> Stamp {
            let name = SafePaths.lastName(request.path)
            guard let item = parent.stamp(name) else { throw Failure.unavailable }
            let directory = item.mode & S_IFMT == S_IFDIR
            guard (directory && request.app != nil) || (item.mode & S_IFMT == S_IFREG && item.links == 1),
                  item.owner == getuid(), item.flags & UInt32(SF_DATALESS) == 0, item.identity.device == trash.info.st_dev,
                  !parent.chain.contains(state.identity), !state.chain.contains(item.identity), !trash.chain.contains(item.identity)
            else { throw Failure.unsupported }
            return item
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
        let item = try locations.inspect(request, state: state)
        let ticket = Ticket(request: request, boundaries: locations.boundaries, item: item, evidence: try request.evidence(validate))
        let sealed = try AES.GCM.seal(JSONEncoder().encode(ticket), using: key(state, create: true), authenticating: Data(env.home.utf8))
        guard let data = sealed.combined else { throw Failure.keyUnavailable }
        return Selection(path: request.path, token: data.base64EncodedString())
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
            guard locations.boundaries == ticket.boundaries, try locations.inspect(request, state: state) == ticket.item
            else { throw Failure.changed }
            let evidence = try request.evidence(validateApp)
            guard (evidence ?? "").utf8.elementsEqual((ticket.evidence ?? "").utf8) else { throw Failure.appRefused }
            return try move(ticket, in: locations)
        } catch {
            let failure = error as? Failure ?? .invalidToken
            return Outcome(path: path, result: failure == .moveFailed ? "failed" : "refused", reason: failure.rawValue)
        }
    }

    private func move(_ ticket: Ticket, in locations: Locations) throws -> Outcome {
        let parent = locations.parent, trash = locations.trash
        let path = ticket.request.path, name = SafePaths.lastName(path)
        let watch = try Watch(parent: parent, name: name, expected: ticket.item)
        func stillBound() -> Bool {
            (try? Locations(ticket.request, home: env.home).boundaries) == ticket.boundaries
        }
        func restore(_ directory: Directory, _ failure: Failure) throws -> Outcome {
            guard rename(directory.descriptor, name, parent.descriptor) == 0 else {
                return Outcome(path: path, result: "failed", destination: directory.path(of: name), reason: Failure.recoveryRequired.rawValue)
            }
            throw failure
        }

        Interrupt.check()
        guard stillBound() else { throw Failure.changed }
        guard trash.vacant(name) else { throw Failure.collision }
        let recovery = "macup-recovery-" + UUID().uuidString
        let stage = try Directory(recovery: recovery, in: parent)
        defer {
            if stage.vacant(name), parent.stamp(recovery)?.identity == stage.identity {
                _ = unlinkat(parent.descriptor, recovery, AT_REMOVEDIR)
            }
        }
        guard parent.stamp(recovery)?.identity == stage.identity, parent.stamp(name) == ticket.item, watch.unchanged else { throw Failure.changed }
        // Darwin cannot condition a rename on an inode. Check the captured entry in private before it can enter Trash.
        guard rename(parent.descriptor, name, stage.descriptor) == 0 else { throw Failure.moveFailed }
        guard stillBound(), parent.stamp(recovery)?.identity == stage.identity, parent.vacant(name),
              ticket.item.matchesMove(stage.stamp(name)), watch.unchanged else {
            return try restore(stage, .changed)
        }
        guard rename(stage.descriptor, name, trash.descriptor) == 0 else {
            return try restore(stage, errno == EEXIST ? .collision : .moveFailed)
        }
        guard stillBound(), parent.vacant(name), ticket.item.matchesMove(trash.stamp(name)), watch.unchanged else {
            // Never take a different item back out of Trash if another writer already replaced the destination.
            guard trash.stamp(name)?.identity == ticket.item.identity else {
                return Outcome(path: path, result: "failed", destination: watch.path, reason: Failure.recoveryRequired.rawValue)
            }
            return try restore(trash, .changed)
        }
        return Outcome(path: path, result: "trashed", destination: env.home + "/.Trash/" + name)
    }

    private func key(_ state: Directory, create: Bool) throws -> SymmetricKey {
        guard state.info.st_uid == getuid(), state.info.st_mode & 0o022 == 0 else { throw Failure.keyUnavailable }
        let name = "review-v1.key"
        let flags = O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK
        if create {
            let file = openat(state.descriptor, name, flags | O_WRONLY | O_CREAT | O_EXCL, 0o600)
            if file >= 0 {
                defer { close(file) }
                let key = SymmetricKey(size: .bits256)
                guard key.withUnsafeBytes({ write(file, $0.baseAddress, $0.count) }) == 32 else { throw Failure.keyUnavailable }
                return key
            }
            guard errno == EEXIST else { throw Failure.keyUnavailable }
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
