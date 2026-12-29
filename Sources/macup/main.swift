import Darwin
import Foundation
import MacupCore

let env: Env
do {
    env = try Env(ProcessInfo.processInfo.environment)
} catch {
    FileHandle.standardError.write(Data((Env.Failure.noHome.message + "\n").utf8))
    exit(1)
}
Names.setLocale(env)

let raw = UnsafeBufferPointer(start: CommandLine.unsafeArgv, count: Int(CommandLine.argc)).dropFirst()
let valid = raw.compactMap { pointer in pointer.flatMap { String(validatingUTF8: $0) } }
let argv: [String]
if valid.count == raw.count {
    argv = valid
} else {
    // CommandLine.arguments replaces malformed bytes with U+FFFD, which may name a different file.
    argv = Array(CommandLine.arguments.dropFirst())
    let storage = Arguments.isStorageRequest(argv)
    if storage || valid.contains("--exclude-dir") {
        exit(OneOff.rejected(storage ? .badStorage(nil, useConfig: !valid.contains("ai")) : .badExclusion(nil), env: env, translations: Translations.json,
                             events: !storage && valid.contains("--events")))
    }
}

/// The command line as 2.9's arguments.sh reads it; one it rejects ends macup with its message.
func parsed(_ argv: [String]) -> Arguments {
    do { return try Arguments.parse(argv) } catch let failure as Arguments.Failure {
        let events = argv.contains("--events") && !Arguments.isStorageRequest(argv)
        exit(OneOff.rejected(failure, env: env, translations: Translations.json, events: events))
    } catch { preconditionFailure("Arguments.parse throws only Arguments.Failure") }
}

let arguments = parsed(argv)
if let storage = arguments.storage { exit(storage.run(arguments, env: env, translations: Translations.json)) }
if let command = arguments.command {
    Schedule.repair(env, translations: Translations.json)
    exit(OneOff.run(command, arguments, env: env, translations: Translations.json, guide: OfflineGuide.archive))
}
// no command word and no run: the menu on a terminal, the help anywhere else
if arguments.action == nil, !arguments.deep {
    switch Menu.run(arguments, env: env, translations: Translations.json) {
    case .done(let status):
        Schedule.repair(env, translations: Translations.json)
        exit(status)
    // first, not last: a trailing --only with no value would take it
    case .run(let word): MainPass.run(parsed([word] + argv), env: env, translations: Translations.json)
    }
}
MainPass.run(arguments, env: env, translations: Translations.json)
