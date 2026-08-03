# dnd

CLI утилита для деплоя .NET приложений на Linux-серверы через SSH.

## Описание

`dnd` (delivery & deploy) — модульная CLI утилита, которая автоматизирует полный цикл деплоя.

## Требования

### На локальной машине

**Устанавливаются автоматически:**
- bash >= 4.0
- curl, ssh, sshpass

**Требуется установка вручную:**
- git
- dotnet SDK 8.0+
- ping (iputils)

### На сервере

- Linux (Ubuntu, Debian, CentOS)
- systemctl (для управления сервисами)

## Установка

### Автоматическая установка

```bash
curl -fsSL https://raw.githubusercontent.com/echo-4droid/dnd/master/install.sh | bash
```

**Что делает скрипт:**
- Определяет ОС и пакетный менеджер
- Устанавливает: `curl`, `ssh`, `sshpass`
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
| `-e` | Окружение и MSBuild-свойство `DeploymentEnvironment` | Нет |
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
Log files in ~/.dnd/logs/:

  Date/Time         Pipeline  Host             Service    Environment  File
  ----------------- -------- ---------------- ---------- ------------ -----------------
  2024-03-02 14:30  net       example.com      myapp      production   20240302-143015.log
  2024-03-01 10:15  net       test.com         api        staging      20240301-101522.log

Total: 2 log files
```

### Рабочий процесс

```
Start
  │
  ├─► Валидация аргументов
  ├─► Проверка подключения
  ├─► Создание git worktree
  ├─► Публикация проекта
  ├─► Архивация
  ├─► Загрузка на сервер
  ├─► Бэкап текущей версии
  ├─► Остановка сервиса
  ├─► Распаковка новой версии
  ├─► Запуск сервиса
  ├─► Проверка статуса
  │
  ├─► Успех ──► Очистка ──► End
  │
  └─► Ошибка ──► Откат ──► End
```

## Логи

### Расположение

```
~/.dnd/logs/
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
cat ~/.dnd/logs/20240302-143015.log

# Последний лог
tail -f ~/.dnd/logs/$(ls -t ~/.dnd/logs/*.log | head -1)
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

## Лицензия

MIT License
