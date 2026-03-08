# dnd

CLI утилита для деплоя .NET приложений на Linux-серверы через SSH.

## Описание

`dnd` (deploy & debug) — модульная CLI утилита, которая автоматизирует полный цикл деплоя:

1. **Сборка** — компиляция .NET проекта в режиме Release
2. **Архивация** — создание ZIP-архива с приложением
3. **Загрузка** — передача архива на сервер по SSH
4. **Бэкап** — автоматическое создание резервной копии текущей версии
5. **Деплой** — остановка сервиса, замена файлов, запуск сервиса
6. **Проверка** — верификация статуса сервиса после деплоя
7. **Откат** — автоматический rollback при ошибке

### Ключевые особенности

- **Модульная архитектура** — команды и пайплайны
- **Git Worktree** — безопасный деплой без влияния на рабочую директорию
- **Автоматический бэкап** — резервная копия перед каждым деплоем
- **Rollback** — автоматический откат при неудачном деплое
- **Логирование** — детальные логи каждого деплоя с метаданными
- **Анимация прогресса** — визуальная индикация выполнения операций

## Требования

### На локальной машине

**Устанавливаются автоматически:**
- bash >= 4.0
- curl, zip, ssh, sshpass, rsync

**Требуется установка вручную:**
- git (для работы с worktree)
- dotnet SDK 8.0+ (для компиляции проекта)
- ping (iputils)

### На сервере

- Linux (Ubuntu, Debian, CentOS)
- systemctl (для управления сервисами)
- sudo права у пользователя
- unzip (для распаковки архива)
- .NET Runtime (для запуска приложения)

## Установка

### Автоматическая установка

```bash
curl -fsSL https://raw.githubusercontent.com/your-username/dd/main/install.sh | bash
```

**Что делает скрипт:**
- Определяет ОС и пакетный менеджер
- Устанавливает: `curl`, `zip`, `ssh`, `sshpass`, `rsync`
- Проверяет наличие `git` и `.NET SDK`
- Создаёт symlink `/usr/local/bin/dnd`

### Проверка установки

```bash
dnd --version
dnd --help
```

## Использование

### Команды

```bash
dnd <command> [OPTIONS]

Commands:
  deploy    Запуск деплоя
  restore   Восстановление из бэкапа
  logs      Управление логами
```

### deploy

Запуск деплоя с указанием пайплайна:

```bash
dnd deploy --net -U admin -H example.com -p 22 \
    -D MyApp \
    -d /opt/myapp \
    -s myapp \
    -e production \
    -r EU
```

**Параметры --net пайплайна:**

| Параметр | Описание | Обязательный |
|----------|----------|--------------|
| `-U` | Пользователь SSH | Да |
| `-H` | Хост сервера | Да |
| `-p` | Порт SSH (по умолчанию 22) | Нет |
| `-D` | Путь к проекту (локально) | Да |
| `-d` | Путь на сервере | Да |
| `-s` | Имя systemd сервиса | Да |
| `-e` | Окружение (production, staging) | Нет |
| `-r` | Регион конфигурации | Нет |

### restore

Восстановление приложения из бэкапа:

```bash
# Интерактивный выбор сервиса и бэкапа
dnd restore -U admin -H example.com

# Автоматический выбор последнего бэкапа
dnd restore -U admin -H example.com -s myapp --last

# С указанием порта
dnd restore -U admin -H example.com -p 2222 -s myapp
```

**Параметры restore:**

| Параметр | Описание | Обязательный |
|----------|----------|--------------|
| `-U` | Пользователь SSH | Да |
| `-H` | Хост сервера | Да |
| `-p` | Порт SSH (по умолчанию 22) | Нет |
| `-s` | Имя сервиса (или интерактивный выбор) | Нет |
| `--last` | Выбрать последний бэкап автоматически | Нет |

### logs

Управление логами деплоя:

```bash
# Список логов с метаданными
dnd logs --list

# Очистка всех логов
dnd logs --clear
```

**Пример вывода --list:**

```
Log files in ~/.deploy/logs/:

  Date/Time         Pipeline  Host             Service    Environment  File
  ----------------- -------- ---------------- ---------- ------------ -----------------
  2024-03-02 14:30  net       example.com      myapp      production   20240302-143015.log
  2024-03-01 10:15  net       test.com         api        staging      20240301-101522.log

Total: 2 log files
```

## Архитектура

### Структура проекта

```
dnd                         # Роутер команд
lib/
  commands/
    deploy.sh               # Команда deploy
    restore.sh              # Команда restore
    logs.sh                 # Команда logs
  pipelines/
    net.sh                  # .NET пайплайн
  env.sh                    # Глобальные переменные
  log.sh                    # Функции логирования
  git.sh                    # Worktree функции
  ui.sh                     # UI функции
install.sh                  # Установщик
AGENTS.md                   # Документация для AI-агентов
```

### Рабочий процесс

```
Start
  │
  ├─► Валидация аргументов
  ├─► Проверка подключения
  ├─► Создание worktree
  ├─► dotnet publish
  ├─► Архивация
  ├─► Загрузка на сервер
  ├─► Бэкап текущей версии
  ├─► Остановка сервиса
  ├─► Распаковка новой версии
  ├─► Запуск сервиса
  ├─► Проверка статуса
  │
  ├─► Успех ──► Очистка worktree ──► End
  │
  └─► Ошибка ──► Откат ──► End
```

## Логи

### Расположение

```
~/.deploy/logs/
├── 20240302-143015.log
├── 20240301-101522.log
└── ...
```

### Формат лога

```
# DEPLOY INFO
# Date: 2024-03-02 14:30:15
# Pipeline: net
# Command: dnd deploy --net -U admin -H example.com ...
# Host: example.com
# Service: myapp
# Environment: production
# Region: EU
# --- OUTPUT ---
[STAGE] Валидация аргументов
  • Проверка наличия обязательных параметров
  • Проверка корректности порта
...
# --- END ---
# Exit code: 0
```

### Просмотр логов

```bash
# Список логов
dnd logs --list

# Просмотр конкретного лога
cat ~/.deploy/logs/20240302-143015.log

# Последний лог
tail -f ~/.deploy/logs/$(ls -t ~/.deploy/logs/*.log | head -1)
```

## Конфигурация приложения

### Фильтрация appsettings

При указании окружения и региона сохраняются только нужные конфиги:

```bash
# Только production
dnd deploy --net ... -e production
# Сохраняется: appsettings.json, appsettings.production.json

# Production + регион
dnd deploy --net ... -e production -r EU
# Сохраняется: appsettings.json, appsettings.production.json, appsettings.production.EU.json
```

## Безопасность

### Рекомендации

1. Используйте SSH-ключи вместо паролей
2. Ограничьте sudo права пользователя на сервере
3. Используйте отдельного пользователя для деплоя
4. Включите StrictHostKeyChecking в production

### Предупреждения

Пароль sudo передаётся через stdin. Убедитесь, что:
- Терминал защищён от несанкционированного доступа
- Логи не содержат чувствительных данных

## Troubleshooting

### Ошибка: "Required tool not found"

```bash
which dotnet zip sshpass ssh git ping
sudo apt install -y zip sshpass iputils-ping
```

### Ошибка: "Invalid credentials"

```bash
ssh -p 22 user@host
sshpass -p 'password' ssh -p 22 user@host echo "OK"
```

### Ошибка: "Permission denied" на сервере

```bash
ssh user@host "sudo -n true"
```

### Ошибка: "Service failed to start"

```bash
ssh user@host "systemctl status myapp.service"
ssh user@host "journalctl -u myapp.service -n 50"
```

## Changelog

### Версия 0.3.1

- Добавлена команда `restore` для восстановления из бэкапа
- Интерактивный выбор сервиса и бэкапа
- Флаг `--last` для автоматического выбора последнего бэкапа

### Версия 0.3.0

- Модульная архитектура с командами и пайплайнами
- Команда `deploy` с флагом `--net`
- Команда `logs` с `--list` и `--clear`
- Логи с метаданными деплоя
- Переименован main.sh -> dnd
- lib/net.sh -> lib/pipelines/net.sh

### Версия 0.2.0

- Реализован git worktree для изолированной сборки
- Удалён старый monolith deploy.sh
- Разделение на модульную архитектуру

### Версия 0.1.0

- Базовая функциональность деплоя
- Git worktree поддержка
- Автоматический rollback

## Лицензия

MIT License

---

*Версия документации: 0.3.1 | Последнее обновление: 2026-03-08*
