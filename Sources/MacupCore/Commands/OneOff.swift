import Darwin
import Foundation

/// The one-off commands (2.9's arguments.sh, after the options are read).
public enum OneOff {
    /// What every one-off command reads: the environment, the config, the language and colours the run settled on.
    struct Context {
        let arguments: Arguments
        let env: Env
        let shell: Shell
        let config: Config
        /// The run's language (--lang, else MACUP_LANG, the config, the system); a default config is written in it.
        let lang: Lang
        let i18n: I18n
        let colors: Colors
        let out: Output
        /// src/i18n/translations.json, for `lang`, which prints in the language it sets.
        let translations: String

        init(_ arguments: Arguments, env: Env, translations: String) {
            self.arguments = arguments
            self.env = env
            self.translations = translations
            shell = Shell(env: env)
            config = Config(env: env)
            // 2.9's core.sh reads the language when it loads, before --lang is looked at: a config sed cannot read says so here
            let initial = Lang.initial(env: env, config: config, shell: shell)
            lang = arguments.lang ?? initial
            i18n = I18n(lang: lang, translationsJSON: translations)
            colors = arguments.noColor ? .off : Colors.initial(env: env)
            out = Output(i18n: I18n(lang: .en, translations: [:]), colors: colors)
        }
    }

    /// Under sudo the config, the reports and the history would become root's, and the next plain run could not write them.
    static func refusesSudo(_ context: Context) -> Bool {
        guard context.env.underSudo, !context.arguments.runsUnderSudo else { return false }
        context.out.write(context.i18n.translate("macup does not need sudo: run it as yourself.") + "\n")
        return true
    }

    /// Runs a one-off command; returns the exit status. `translations` is src/i18n/translations.json.
    public static func run(_ command: Arguments.Command, _ arguments: Arguments, env: Env, translations: String) -> Int32 {
        env.apply()
        let context = Context(arguments, env: env, translations: translations)
        let out = context.out
        if refusesSudo(context) { return 1 }
        switch command {
        case .version:
            out.write("macup \(Env.version)\n")
        case .help:
            out.write(Help.text(lang: context.lang, colors: context.colors, conf: env.paths.tildify(env.conf)))
        case .docs:
            let url = "https://macup.pages.dev/"
            let status = runTool(["open", url], context.shell)
            if status != 0 { Shell.writeText(url + "\n", to: 2) }
            return status
        case .tasks:
            out.write(TasksCommand.text(context, json: arguments.json))
        case .history:
            out.write(arguments.json ? History.json(context) : History.text(context))
        case .last:
            FileHandle.standardOutput.write(Reports.last(context))
        case .reports:
            return Reports.run(context)
        case .config:
            return ConfigLang.open(context)
        case .lang:
            return ConfigLang.choose(context)
        case .uninstall:
            return Uninstall.run(context, selfPath: SelfPath.current())
        case .selfUpdate:
            return SelfUpdate.run(context)
        case .schedule:
            return Schedule.run(context)
        }
        return 0
    }

    /// What 2.9's arguments.sh says and exits with for a command line it rejects. core.sh has read the language by then: a config
    /// sed cannot read says so first.
    public static func rejected(_ failure: Arguments.Failure, env: Env, translations: String, events: Bool = false, fd: Int32 = 1) -> Int32 {
        let initial: Lang
        switch failure {
        case .badStorage(let lang, let useConfig): initial = StorageCommand.language(lang, env: env, useConfig: useConfig)
        case .badExclusion(let lang): initial = StorageCommand.language(lang, env: env)
        default: initial = Lang.initial(env: env, config: Config(env: env), shell: Shell(env: env))
        }
        let text: String, status: Int32
        switch failure {
        case .badStorage:
            let i18n = I18n(lang: initial, translationsJSON: translations)
            text = i18n.translate("Invalid storage arguments. See macup help.") + "\n"
            status = 2
            if !events { Shell.writeText(text, to: 2); return status }
        case .badExclusion:
            let i18n = I18n(lang: initial, translationsJSON: translations)
            text = i18n.translate("Use --exclude-dir with a deep check and an existing absolute folder without symbolic links.") + "\n"
            status = 2
        case .badLevel:
            (text, status) = ("--level: safe | standard | aggressive\n", 2)
        case .badLang:
            (text, status) = ("--lang: en | uk | ru\n", 2)
        case .unknownCommand(let word, let lang):
            let i18n = I18n(lang: lang ?? initial, translationsJSON: translations)
            text = i18n.format("Unknown command: %s", args: [word]) + "\n"
                + i18n.translate("Type  macup  for the menu or  macup help  for all commands.") + "\n"
            status = 1
        }
        // a program that asked for --events reads one JSON line, never plain text
        if events {
            Events(fd: fd).end(Events.refused(code: "bad_argument", message: Bash.substitution(text), pid: nil, holder: nil))
        } else {
            Shell.writeText(text, to: fd)
        }
        return status
    }

    /// 127 and bash's message when the tool is not there.
    static func runTool(_ argv: [String], _ shell: Shell) -> Int32 {
        guard let pid = shell.spawn(argv) else {
            Shell.writeText("macup: \(argv.first ?? ""): command not found\n", to: 2)
            return 127
        }
        return Shell.wait(pid)
    }
}
