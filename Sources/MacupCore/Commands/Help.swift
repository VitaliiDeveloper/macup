/// `macup help`. ArgumentsTests holds the texts as fixtures.
public enum Help {
    /// `usage`: the help in the run's language; `conf` is the config path as the user writes it (~/…).
    public static func text(lang: Lang, colors: Colors, conf: String) -> String {
        switch lang {
        case .uk:
            """
            \(colors.bold)macup\(colors.reset) \(Env.version) — догляд за Маком однією командою

            Просто набери  \(colors.bold)macup\(colors.reset)  — з'явиться меню.

            Команди
              macup check        Перевірити все, потім вибрати, що почистити (або нічого)
              macup apps         Які програми поза Homebrew і App Store мають новішу версію (нічого не встановлює)
              macup all          Оновити інструменти, очистити за налаштуваннями й перевірити Mac
              macup update       Лише оновлення (плюс перевірки)
              macup clean        Очистити за налаштуваннями й перевірити Mac
                                 Команди all і clean можуть видалити файли назавжди.
              macup last         Останній звіт
              macup history      Тренди: вільне місце, swap, батарея, звільнене місце
              macup reports      Кількість і розмір звітів. macup reports clean видаляє їх назавжди.
              macup tasks        Усі задачі з id і чи вони увімкнені
              macup config       Створити або відкрити файл налаштувань
              macup lang         Змінити мову (en, uk, ru)
              macup self-update  Встановити свіжу версію з GitHub (через Homebrew: brew upgrade macup)
              macup schedule     Необов'язково: перевірка за розкладом зі сповіщенням (weekly, daily, off)
              macup uninstall    Видалити macup і все, що він створив; --yes без питання
              macup docs         Відкрити довідку в браузері навіть без інтернету
              macup help         Ця довідка

            Місце на диску (використовуй абсолютні шляхи без символічних посилань)
              macup storage scan FOLDER [--exclude-dir FOLDER]... [--changes]
              macup storage duplicates FOLDER [--exclude-dir FOLDER]...
              macup storage apps
              macup storage ai [--exclude-dir FOLDER]...
              macup storage review FOLDER --file FILE [--file FILE]... [--exclude-dir FOLDER]...
              macup storage review-app APP [--related PATH]...
              macup storage trash TOKEN [--token TOKEN]...

              scan показує вміст папки, великі файли, інсталятори й архіви.
              Старі завантаження видно лише під час сканування домашньої папки або ~/Downloads.
              Це файли й папки безпосередньо в ~/Downloads, востаннє змінені щонайменше 91 добу тому.
              scan і duplicates пропускають пакети та хмарні файли без локальної копії.
              У тексті розміри в KiB, MiB тощо округлено. Додай --json, щоб отримати точну кількість байтів.
              --changes порівнює лише повні сканування тієї самої папки з однаковими винятками.
              З цією опцією macup пропускає ~/Library/Application Support/macup і зберігає там підсумки груп.
              duplicates порівнює вміст файлів і пропускає файли з логічним розміром 0 байтів.
              duplicates і apps лише звітують. Різні файли можуть займати ті самі блоки на диску.
              ai показує розміри локальних даних Codex, Claude Code і Claude Desktop.
              apps показує першу проблему. Пропущене посилання на програму блокує --related для всіх програм.
              review і review-app можуть створити локальний ключ. Строк дії приватних токенів необмежений.
              review-app вибирає програму й лише вказані супутні дані. Перед введенням токена перевір шлях.
              Можна переміщувати лише власні об’єкти. Папка ~/.Trash має існувати на тому самому томі.
              trash переміщує вибране в Кошик по черзі без запиту. Помилка не скасовує попередніх дій.
              Якщо ім’я в Кошику зайняте, macup пробує додати номер і нічого не перезаписує.
              Після Ctrl-C macup дочекається завершення поточного переміщення. Перевір кожен результат.
              Команди storage підтримують --json, --lang і --no-color. Опція --events недоступна.

            Опції (до будь-якої команди запуску)
              --level РІВЕНЬ     Що можуть видаляти clean/all: safe (типово), standard, aggressive
              --deep             Ще й найбільші папки, старі Downloads, артефакти збірки в проєктах
                                 (macup --deep без команди — глибока перевірка)
                                 Враховує розмір локальних пакетів без переліку їхнього вмісту.
              --exclude-dir ШЛЯХ Пропустити папку під час глибокої перевірки. Опцію можна повторювати.
                                 Винятки для перевірки не захищають файли від очищення.
              --skip a,b         Пропустити задачі на цей запуск, напр. --skip 'update.brew,clean.*'
              --only a,b         Виконати лише ці задачі, напр. --only 'check.*'
              --enable a,b       Увімкнути вимкнені типово задачі на цей запуск, напр. --enable clean.trash
              --lang en|uk|ru    Мова для цього запуску
              --no-color         Без кольорів
              --quiet            Лише підсумок (усе інше — у звіті)
              --json             Увесь результат одним JSON-об'єктом, для скриптів та інших програм
                                 (також: macup tasks --json, macup history --json, macup reports --json)
              --pick КЛЮЧ,…      Очистити за ключем із macup check --json без запиту.
                                 Ключі папок і груп можуть назавжди видалити й нові файли.
              --events           З --json: по JSON-об'єкту на рядок, поки йде перевірка чи чистка

            Код виходу: 0 — готово · 2 — хибні аргументи · 3 — помилка або неповне сканування · 130 — перервано.
            Після перевірки вибери, що очистити. Команди review і review-app нічого не переміщують.
            Типово check, apps, update, clean і all видаляють старі звіти й скорочують історію та schedule.log
            навіть з --only. Щоб їх зберегти, додай --skip clean.reports або --skip 'clean.*'.
            macup усе одно створить новий звіт і додасть запис до історії.
            Рівні: safe — відновиться само · standard — перекачається · aggressive — програми можуть вийти з акаунта.
            Звіти: ~/Library/Logs/macup/
            Налаштування: \(conf)

            """
        case .ru:
            """
            \(colors.bold)macup\(colors.reset) \(Env.version) — уход за Маком одной командой

            Просто наберите  \(colors.bold)macup\(colors.reset)  — появится меню.

            Команды
              macup check        Проверить всё, потом выбрать, что почистить (или ничего)
              macup apps         У каких приложений вне Homebrew и App Store есть новая версия (ничего не устанавливает)
              macup all          Обновить инструменты, очистить по настройкам и проверить Mac
              macup update       Только обновления (плюс проверки)
              macup clean        Очистить по настройкам и проверить Mac
                                 Команды all и clean могут удалить файлы навсегда.
              macup last         Последний отчёт
              macup history      Тренды: свободное место, swap, батарея, освобождённое место
              macup reports      Число и размер отчётов. macup reports clean удаляет их навсегда.
              macup tasks        Все задачи с id и включены ли они
              macup config       Создать или открыть файл настроек
              macup lang         Сменить язык (en, uk, ru)
              macup self-update  Установить свежую версию с GitHub (через Homebrew: brew upgrade macup)
              macup schedule     Необязательно: проверка по расписанию с уведомлением (weekly, daily, off)
              macup uninstall    Удалить macup и всё, что он создал; --yes без вопроса
              macup docs         Открыть справку в браузере даже без интернета
              macup help         Эта справка

            Место на диске (используйте абсолютные пути без символических ссылок)
              macup storage scan FOLDER [--exclude-dir FOLDER]... [--changes]
              macup storage duplicates FOLDER [--exclude-dir FOLDER]...
              macup storage apps
              macup storage ai [--exclude-dir FOLDER]...
              macup storage review FOLDER --file FILE [--file FILE]... [--exclude-dir FOLDER]...
              macup storage review-app APP [--related PATH]...
              macup storage trash TOKEN [--token TOKEN]...

              scan показывает содержимое папки, большие файлы, установщики и архивы.
              Старые загрузки видны только при сканировании домашней папки или ~/Downloads.
              Это файлы и папки прямо в ~/Downloads, с последнего изменения которых прошло не менее 91 дня.
              scan и duplicates пропускают пакеты и облачные файлы без локальной копии.
              В тексте размеры в KiB, MiB и более крупных единицах округлены. Для точного числа байтов добавьте --json.
              --changes сравнивает только полные сканирования одной и той же папки с одинаковыми исключениями.
              С этой опцией macup пропускает ~/Library/Application Support/macup и сохраняет там итоги групп.
              duplicates сравнивает содержимое файлов и пропускает файлы с логическим размером 0 байтов.
              duplicates и apps только показывают результаты. Файлы могут занимать одни и те же блоки.
              ai показывает размеры локальных данных Codex, Claude Code и Claude Desktop.
              apps показывает первую проблему. Пропущенная ссылка на приложение блокирует --related для всех приложений.
              review и review-app могут создать локальный ключ. Срок действия приватных токенов не ограничен.
              review-app выбирает приложение и только указанные данные. Перед вводом токена проверьте путь.
              Можно перемещать только свои объекты с того же тома, на котором находится папка ~/.Trash.
              trash перемещает выбранное в Корзину по очереди без запроса. Ошибка не отменяет предыдущих действий.
              Если имя в Корзине занято, macup пробует добавить номер и ничего не перезаписывает.
              После Ctrl-C macup дождётся завершения текущего перемещения. Проверьте каждый результат.
              Команды storage поддерживают --json, --lang и --no-color. Опция --events недоступна.

            Опции (к любой команде запуска)
              --level УРОВЕНЬ    Что могут удалять clean/all: safe (по умолчанию), standard, aggressive
              --deep             Ещё и самые большие папки, старые Downloads, артефакты сборки в проектах
                                 (macup --deep без команды — глубокая проверка)
                                 Учитывает размер локальных пакетов без вывода их содержимого.
              --exclude-dir ПУТЬ Пропустить папку при глубокой проверке. Опцию можно повторять.
                                 Исключения для проверки не защищают файлы от очистки.
              --skip a,b         Пропустить задачи в этом запуске, напр. --skip 'update.brew,clean.*'
              --only a,b         Выполнить только эти задачи, напр. --only 'check.*'
              --enable a,b       Включить выключенные по умолчанию задачи на этот запуск, напр. --enable clean.trash
              --lang en|uk|ru    Язык для этого запуска
              --no-color         Без цветов
              --quiet            Только итог (всё остальное — в отчёте)
              --json             Весь результат одним JSON-объектом, для скриптов и других программ
                                 (также: macup tasks --json, macup history --json, macup reports --json)
              --pick КЛЮЧ,…      Очистить по ключу из macup check --json без запроса.
                                 Ключи папок и групп могут навсегда удалить и новые файлы.
              --events           С --json: по JSON-объекту на строку, пока идёт проверка или очистка

            Код выхода: 0 — готово · 2 — неверные аргументы · 3 — ошибка или неполное сканирование · 130 — прервано.
            После проверки выберите, что очистить. Команды review и review-app ничего не перемещают.
            По умолчанию check, apps, update, clean и all удаляют старые отчёты и сокращают историю и schedule.log
            даже с --only. Чтобы их сохранить, добавьте --skip clean.reports или --skip 'clean.*'.
            macup всё равно создаст новый отчёт и добавит запись в историю.
            Уровни: safe — восстановится само · standard — скачается заново · aggressive — приложения могут выйти из аккаунта.
            Отчёты: ~/Library/Logs/macup/
            Настройки: \(conf)

            """
        case .en:
            """
            \(colors.bold)macup\(colors.reset) \(Env.version) — keep your Mac healthy from one command

            Just type  \(colors.bold)macup\(colors.reset)  to get a menu.

            Commands
              macup check        Check everything, then pick what to clean (or nothing)
              macup apps         Which apps outside Homebrew and the App Store have a newer version (installs nothing)
              macup all          Update tools, clean at the configured level and run checks
              macup update       Updates only (plus checks)
              macup clean        Clean at the configured level and run checks
                                 Both all and clean can permanently delete files.
              macup last         Show the latest report
              macup history      Trends across runs: free space, swap, battery, freed space
              macup reports      Report count and size. macup reports clean permanently deletes reports.
              macup tasks        List every task id and whether it's on
              macup config       Create or open your config file
              macup lang         Change language (en, uk, ru)
              macup self-update  Install the latest macup from GitHub (with Homebrew: brew upgrade macup)
              macup schedule     Optional: a scheduled check with a notification (weekly, daily, off)
              macup uninstall    Remove macup and everything it made; --yes skips the question
              macup docs         Open the guide in your browser, even offline
              macup help         This help

            Storage (use absolute paths without symbolic links)
              macup storage scan FOLDER [--exclude-dir FOLDER]... [--changes]
              macup storage duplicates FOLDER [--exclude-dir FOLDER]...
              macup storage apps
              macup storage ai [--exclude-dir FOLDER]...
              macup storage review FOLDER --file FILE [--file FILE]... [--exclude-dir FOLDER]...
              macup storage review-app APP [--related PATH]...
              macup storage trash TOKEN [--token TOKEN]...

              scan lists immediate contents, large files, installers and archives.
              Old downloads appear only when scanning your home folder or ~/Downloads.
              These are files and folders directly in ~/Downloads last modified at least 91 full days ago.
              scan and duplicates skip packages and cloud placeholders.
              Text shows bytes or rounded sizes in KiB, MiB and larger units. Use --json for exact byte counts.
              --changes compares disk use across complete scans of the same folder with the same exclusions.
              It skips ~/Library/Application Support/macup and saves group totals there.
              Use duplicates to compare file contents. It skips files with a logical size of 0 bytes.
              duplicates and apps only report findings. Files can share disk blocks.
              ai reports local disk usage for Codex, Claude Code and Claude Desktop.
              apps shows the first problem. A skipped app link blocks --related for all apps.
              review and review-app can create a local key. Their private tokens have no time limit.
              review-app covers the app and only the data you name. Check each path before using its token.
              You can move only items you own. Your ~/.Trash folder must already exist on the same volume.
              trash tries each move in order without asking. A failure leaves earlier moves in place.
              If a name is taken in Trash, macup tries numbered names. It never overwrites an item.
              After Ctrl-C, macup waits for the current move. Check each outcome before retrying.
              Storage commands accept --json, --lang and --no-color. They do not support --events.

            Options (combine with any run command)
              --level LEVEL      What clean/all may remove: safe (default), standard, aggressive
              --deep             Also scan the largest folders, Downloads and project build artifacts
                                 (macup --deep on its own is a deep check)
                                 Counts local packages without listing their contents.
              --exclude-dir DIR  Skip this folder in a deep check. Repeat for more folders.
                                 Scan exclusions do not protect files from cleanup.
              --skip a,b         Skip task ids for this run, e.g. --skip 'update.brew,clean.*'
              --only a,b         Run only these task ids, e.g. --only 'check.*'
              --enable a,b       Turn on opt-in tasks for this run, e.g. --enable clean.trash
              --lang en|uk|ru    Language for this run
              --no-color         Plain output
              --quiet            Only the summary (the rest is in the report)
              --json             The whole result as one JSON object, for scripts and other programs
                                 (also: macup tasks --json, macup history --json, macup reports --json)
              --pick KEY,…       Clean by key from macup check --json without asking.
                                 Folder and group keys can permanently delete new files too.
              --events           With --json: one JSON object per line while a check or a clean runs

            Exit status: 0 done · 2 bad arguments · 3 failed step or incomplete scan · 130 interrupted.
            After a check, choose what to clean. Storage review moves nothing.
            By default, check, apps, update, clean and all delete old reports and trim history and schedule.log,
            even with --only. Use --skip clean.reports or --skip 'clean.*' to keep them.
            macup still writes a new report and adds a history entry.
            Levels: safe rebuilds itself · standard downloads again · aggressive may sign apps out.
            Reports: ~/Library/Logs/macup/
            Config: \(conf)

            """
        }
    }
}
