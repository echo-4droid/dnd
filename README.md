# deploy.sh

Автоматизированный скрипт для деплоя .NET приложений на Linux-серверы через SSH.

## 📖 Описание

`deploy.sh` — это bash-скрипт, который автоматизирует полный цикл деплоя .NET приложений:

1. **Сборка** — компиляция .NET проекта в режиме Release
2. **Архивация** — создание ZIP-архива с приложением
3. **Загрузка** — передача архива на сервер по SSH
4. **Бэкап** — автоматическое создание резервной копии текущей версии
5. **Деплой** — остановка сервиса, замена файлов, запуск сервиса
6. **Проверка** — верификация статуса сервиса после деплоя
7. **Откат** — автоматический rollback при ошибке

### Ключевые особенности

- ✅ **Git Worktree** — безопасный деплой без влияния на вашу рабочую директорию
- ✅ **Автоматический бэкап** — резервная копия перед каждым деплоем
- ✅ **Rollback** — автоматический откат при неудачном деплое
- ✅ **Валидация** — проверка окружения перед началом работы
- ✅ **Логирование** — детальное логирование всех операций
- ✅ **Анимация прогресса** — визуальная индикация выполнения операций

## 📋 Требования

### На локальной машине

**Требуемые зависимости (устанавливаются автоматически):**
- **bash** ≥ 4.0
- **curl** (для загрузок)
- **zip** (для архивации)
- **ssh** (OpenSSH)
- **sshpass** (для SSH-аутентификации по паролю)

**Требуемые зависимости (устанавливаются вручную):**
- **git** (для работы с worktree)
- **dotnet** SDK 8.0+ (для компиляции проекта)

### На сервере

- **Linux** (Ubuntu, Debian, CentOS)
- **systemctl** (для управления сервисами)
- **sudo** права у пользователя
- **unzip** (для распаковки архива)
- **.NET Runtime** (для запуска приложения)

## 🚀 Установка

### Автоматическая установка

Скрипт установит зависимости и создаст глобальный алиас `deploy`:

```bash
# Скачать и запустить скрипт установки
curl -fsSL https://raw.githubusercontent.com/your-username/dd/main/install.sh | bash

# Или через wget
wget -qO- https://raw.githubusercontent.com/your-username/dd/main/install.sh | bash
```

**Что делает скрипт:**
- ✅ Определяет ОС и пакетный менеджер
- ✅ Устанавливает: `curl`, `zip`, `ssh`, `sshpass`
- ✅ Проверяет наличие `git` (требуется установка вручную)
- ✅ Проверяет наличие `.NET SDK` (требуется установка вручную)
- ✅ Создаёт symlink в `/usr/local/bin/deploy`
- ✅ Делает скрипт исполняемым

**Важно:** Скрипт завершится с ошибкой, если не установлены `git` или `.NET SDK`.

### Проверка установки

После установки скрипт создаёт глобальный алиас `deploy`:

```bash
# Проверить версию
deploy --version

# Показать справку
deploy --help
```

## 📖 Использование

### Быстрый старт

После установки используйте команду `deploy`:

```bash
deploy -U user -H 192.168.1.100 -p 22 \
    -D path/to/project \
    -d /var/www/myapp \
    -s myapp.service
```

### Параметры

| Параметр | Описание | Пример |
|----------|----------|--------|
| `-U` | Пользователь SSH | `admin` |
| `-H` | Хост сервера | `192.168.1.100` |
| `-p` | Порт SSH | `22` |
| `-D` | Путь к проекту (относительно скрипта) | `src/MyApp` |
| `-d` | Путь размещения на сервере | `/var/www/myapp` |
| `-s` | Имя systemd сервиса | `myapp.service` |
| `-e` | Окружение (опционально) | `production` |
| `-r` | Регион rollup (опционально) | `EU` |
| `-h` | Показать справку | — |
| `-v` | Показать версию | — |

### Примеры

#### Базовый деплой

```bash
deploy -U admin -H example.com -p 22 \
    -D MyApp \
    -d /opt/myapp \
    -s myapp
```

#### Деплой с указанием окружения

```bash
deploy -U admin -H example.com -p 22 \
    -D MyApp \
    -d /opt/myapp \
    -s myapp \
    -e production
```

#### Деплой с регионом

```bash
deploy -U admin -H example.com -p 22 \
    -D MyApp \
    -d /opt/myapp \
    -s myapp \
    -e production \
    -r EU
```

### Рабочий процесс

```mermaid
flowchart TD
    A[Start] --> B[Validate Environment]
    B --> C[Request Password]
    C --> D[Validate SSH Credentials]
    D --> E[Create Git Worktree]
    E --> F[dotnet publish]
    F --> G[Archive application]
    G --> H[Upload to server]
    H --> I[Create backup]
    I --> J[Stop service]
    J --> K[Deploy new version]
    K --> L[Start service]
    L --> M[Verify service status]
    M --> N{Success?}
    N -->|Yes| O[Cleanup backup]
    N -->|No| P[Rollback]
    O --> Q[Remove worktree]
    P --> Q
    Q --> R[End]
    
    style A fill:#4CAF50,color:#fff
    style R fill:#4CAF50,color:#fff
    style N fill:#FF9800,color:#fff
    style P fill:#f44336,color:#fff
```

## 🔧 Конфигурация

### Структура проекта

```
dd/
├── deploy.sh          # Основной скрипт
├── README.md          # Документация
└── <project>/         # Ваш .NET проект
    ├── MyApp.csproj
    ├── Program.cs
    └── bin/
        └── app.zip    # Созданный архив
```

### Логи

Операции логируются в `~/.deploy/logs/`:

```
~/.deploy/logs/
├── publish.log
├── archivate.log
├── upload.log
├── deploy.log
├── backup.log
├── restore.log
├── cleanup.log
└── worktree.log
```

### Файлы конфигурации приложения

Скрипт поддерживает фильтрацию `appsettings.*.json` файлов:

- При указании `-e production` сохраняются:
  - `appsettings.json`
  - `appsettings.production.json`
- При указании `-r EU` дополнительно сохраняется:
  - `appsettings.production.EU.json`

## 🔐 Безопасность

### Рекомендации

1. **Используйте SSH-ключи** вместо паролей (требует модификации скрипта)
2. **Ограничьте sudo права** пользователя на сервере
3. **Используйте отдельного пользователя** для деплоя
4. **Включите StrictHostKeyChecking** в production

### Предупреждения

⚠️ Скрипт хранит пароль в переменной окружения. Убедитесь, что:
- Терминал защищён от несанкционированного доступа
- Логи не содержат чувствительных данных
- Сессия завершается после работы

## 📊 Логи

Все операции логируются в `~/.deploy/logs/`:

```bash
# Просмотр последнего деплоя
tail -f ~/.deploy/logs/deploy.log

# Просмотр всех логов
ls -la ~/.deploy/logs/
```

## 🐛 Troubleshooting

### Ошибка: "Required tool not found"

```bash
# Проверка установленных инструментов
which dotnet zip sshpass ssh scp git

# Установка недостающих
sudo apt install -y zip sshpass
```

### Ошибка: "Invalid credentials or unable to connect"

```bash
# Проверка SSH подключения
ssh -p 22 user@host

# Проверка sshpass
sshpass -p 'password' ssh -p 22 user@host echo "OK"
```

### Ошибка: "Project directory does not exist"

Убедитесь, что путь указан относительно скрипта:

```bash
# Если скрипт в /home/user/dd/
# Путь -D MyApp ищет /home/user/dd/MyApp/
```

### Ошибка: "Permission denied" на сервере

Проверьте sudo права:

```bash
# Проверка
ssh user@host "sudo -n true"

# Если ошибка, добавьте пользователя в sudoers
```

### Ошибка: "Service failed to start"

```bash
# Проверка статуса сервиса
ssh user@host "systemctl status myapp.service"

# Просмотр логов сервиса
ssh user@host "journalctl -u myapp.service -n 50"

# Просмотр логов деплоя
tail -n 50 ~/.deploy/logs/deploy.log
```

## 🤝 Вклад в проект

### Отчёт об ошибке

1. Проверьте существующие issues
2. Создайте новый issue с описанием проблемы
3. Приложите логи из `logs/`

### Предложение улучшения

1. Опишите проблему, которую решает улучшение
2. Предложите реализацию
3. Создайте pull request

## 📝 Changelog

### Версия 1.3.2

- ✅ Добавлена проверка возврата setup_worktree: скрипт теперь корректно завершается при ошибке создания worktree

### Версия 1.3.1

- ✅ Исправлена валидация .csproj файлов: используется `ls` с `grep` вместо некорректной проверки

### Версия 1.3.0

- ✅ Изменено расположение логов: `~/.deploy/logs/` (не требует sudo)
- ✅ Исправлено использование директории проекта: теперь используется рабочая директория (`WORK_DIR`), а не директория скрипта (`SCRIPT_DIR`)

### Версия 1.2.0

- ✅ Исправлена обработка прерываний в progress_wrapper
- ✅ Добавлена проверка backup перед restore
- ✅ Улучшена обработка ошибок worktree
- ✅ Добавлена проверка пустого пароля
- ✅ Вынесены константы анимации
- ✅ Переименованы переменные в snake_case
- ✅ Добавлена версия скрипта (--version)
- ✅ Добавлена документация для функций

### Версия 1.1.0

- ✅ Добавлена функция check_dependencies()
- ✅ Исправлена передача пароля (heredoc)
- ✅ Добавлены таймауты SSH

### Версия 1.0.0

- ✅ Начальная версия
- ✅ Базовая функциональность деплоя
- ✅ Git worktree поддержка
- ✅ Автоматический rollback

## 📄 Лицензия

MIT License

## 📞 Контакты

- **Issues**: [GitHub Issues](link-to-issues)
- **Email**: your-email@example.com

---

*Версия документации: 1.3.2 | Последнее обновление: 2026-02-24*
