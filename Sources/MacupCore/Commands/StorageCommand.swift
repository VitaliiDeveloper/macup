import Darwin
import Foundation

extension StorageCommand {
    // Standalone commands must not start defaults or any of the ordinary check tools.
    static func language(_ language: Lang?, env: Env, useConfig: Bool = true) -> Lang {
        if let language { return language }
        let code = env.langHook ?? (useConfig ? Config(env: env).value("language", "") : "")
        if !code.isEmpty { return Lang(rawValue: code) ?? .en }
        let preferred = Locale.preferredLanguages.first?.prefix(2) ?? "en"
        return Lang(rawValue: String(preferred)) ?? .en
    }

    public func run(_ arguments: Arguments, env: Env, translations: String) -> Int32 {
        let shell = Shell(env: env)
        let json = arguments.json
        var outcomes = [ReviewedTrash.Outcome]()
        let i18n = I18n(lang: Self.language(arguments.lang, env: env, useConfig: self != .ai), translationsJSON: translations)
        let out = Output(i18n: i18n, colors: .off)
        func errorLine(_ message: String) { Shell.writeText(message + "\n", to: 2) }
        func emitOutcomes() -> Int32 {
            if json {
                do { out.write(try Self.json("outcomes", outcomes) + "\n") }
                catch {
                    for outcome in outcomes { errorLine(outcome.text(i18n)) }
                    return 3
                }
            } else {
                out.write(outcomes.map { $0.text(i18n) + "\n" }.joined())
            }
            return outcomes.allSatisfy { $0.result == "trashed" } ? 0 : 3
        }
        Interrupt.install({
            if case .trash = self { _ = emitOutcomes() }
            errorLine(i18n.translate("Storage operation interrupted."))
            exit(130)
        }, pipeClosed: { exit(141) }, shell: shell)
        defer { Interrupt.disarm() }
        if env.underSudo {
            errorLine(i18n.translate("macup does not need sudo: run it as yourself."))
            return 1
        }
        let policy = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        var previousPolicy: Int32?
        if self == .ai {
            let previous = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
            guard previous >= 0, setiopolicy_np(policy, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
                errorLine(i18n.translate("Could not prevent cloud downloads during the AI storage scan."))
                return 3
            }
            previousPolicy = previous
        }
        defer { if let previousPolicy { setiopolicy_np(policy, IOPOL_SCOPE_THREAD, previousPolicy) } }
        let exclusions: ScanExclusions
        do { exclusions = try ScanExclusions(paths: arguments.excludedDirectories) }
        catch {
            errorLine(i18n.translate("Each --exclude-dir must name an existing absolute folder without symbolic links."))
            return 2
        }
        Interrupt.check()
        let service = ReviewedTrash(env: env)
        let apps = StorageApps(shell: shell)

        func show(_ report: StorageReport) -> Int32 {
            out.write((json ? "{\"storage\":\(report.json)}" : report.text(i18n)) + "\n")
            return report.incomplete || report.groups.contains(where: \.incomplete) ? 3 : 0
        }

        func refused(_ failure: ReviewedTrash.Failure, detail: String? = nil) -> Int32 {
            Interrupt.check()
            let reason = detail.map { " " + $0 } ?? ""
            errorLine(i18n.format("Storage review refused (%s).", failure.rawValue) + reason)
            if json { out.write("{\"selections\":[]}\n") }
            return failure == .invalidPath || failure == .outsideScope ? 2 : 3
        }

        do {
            let selections: [ReviewedTrash.Selection]
            switch self {
            case .scan(let root, let changes):
                if !changes { return show(StorageWalker(exclusions: exclusions).scan(scope: root, home: env.home)) }
                var report = StorageReport(scope: root)
                do {
                    report = try StorageChanges(env: env).scan(scope: root, exclusions: exclusions,
                                                               beforeBaselineUpdate: { report = $0 }) { walker in
                        walker.scan(scope: root, home: env.home)
                    }
                } catch {
                    report.incomplete = true
                    errorLine(i18n.translate("Could not update the storage baseline."))
                }
                return show(report)
            case .duplicates(let root):
                return show(StorageWalker(exclusions: exclusions).duplicates(scope: root))
            case .apps:
                let report = apps.inventory()
                out.write((json ? try report.json() : report.text(i18n)) + "\n")
                return report.incomplete ? 3 : 0
            case .ai:
                let reports = AIStorageInventory.scan(home: env.home, exclusions: exclusions)
                Interrupt.check()
                let incomplete = reports.contains(where: \.incomplete)
                out.write((json ? "{\"ai_storage\":{\"incomplete\":\(incomplete),\"tools\":[\(reports.map(\.json).joined(separator: ","))]}}"
                               : reports.map { $0.text(i18n) }.joined(separator: "\n\n")) + "\n")
                return incomplete ? 3 : 0
            case .review(let root, let files):
                selections = try service.reviewFiles(scope: root, paths: files, exclusions: exclusions)
            case .reviewApp(let app, let related):
                selections = try apps.review(app: app, related: related)
            case .trash(let tokens):
                for token in tokens {
                    Interrupt.check()
                    Interrupt.hold()
                    outcomes.append(service.consume(token, validateApp: apps.validate))
                    Interrupt.release()
                }
                return emitOutcomes()
            }
            if json {
                out.write(try Self.json("selections", selections) + "\n")
            } else {
                out.write(i18n.translate("Nothing moved. Keep these review tokens private.") + "\n")
                for selection in selections { out.write("\(JSON.quoted(selection.path))\n  \(selection.token)\n") }
            }
            return 0
        } catch let issue as AppInventory.UnverifiedPath {
            return refused(.appRefused, detail: issue.message(i18n))
        } catch let reason as AppInventory.Refusal {
            return refused(.appRefused, detail: i18n.translate(reason.rawValue))
        } catch let failure as ReviewedTrash.Failure {
            return refused(failure)
        } catch {
            Interrupt.check()
            errorLine(i18n.translate("Storage operation failed."))
            return 3
        }
    }

    private static func json<Item: Encodable>(_ name: String, _ items: [Item]) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode([name: items]), as: UTF8.self)
    }
}
