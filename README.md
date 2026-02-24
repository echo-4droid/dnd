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

- **bash** ≥ 4.0
- **dotnet** SDK (для компиляции проекта)
- **zip** (для архивации)
- **sshpass** (для SSH-аутентификации по паролю)
- **ssh** (OpenSSH)
- **scp** (для передачи файлов)
- **git** (для работы с worktree)

### На сервере

- **Linux** (Ubuntu, Debian, CentOS)
- **systemctl** (для управления сервисами)
- **sudo** права у пользователя
- **unzip** (для распаковки архива)
- **.NET Runtime** (для запуска приложения)

## 🚀 Установка

### Быстрая установка (рекомендуется)

Автоматическая установка всех зависимостей:

```bash
# Скачать и запустить скрипт установки
curl -fsSL https://raw.githubusercontent.com/your-username/dd/main/install.sh | bash

# Или через wget
wget -qO- https://raw.githubusercontent.com/your-username/dd/main/install.sh | bash
```

Скрипт автоматически:
- Определит вашу ОС и пакетный менеджер
- Установит все необходимые зависимости
- Настроит глобальный алиас `deploy`
- Установит .NET SDK (если не установлен)

### Ручная установка

#### 1. Клонирование репозитория

```bash
git clone <repository-url>
cd dd
```

#### 2. Запуск скрипта установки

```bash
chmod +x install.sh
./install.sh
```

#### 3. Проверка установки

```bash
deploy --version
deploy --help
```

### Ручная установка зависимостей

Если вы предпочитаете установить зависимости вручную:

#### Ubuntu/Debian

```bash
sudo apt update
sudo apt install -y zip sshpass git curl
```

#### CentOS/RHEL

```bash
sudo yum install -y zip sshpass git curl
```

#### Fedora

```bash
sudo dnf install -y zip sshpass git curl
```

#### Arch Linux

```bash
sudo pacman -S zip sshpass git curl
```

#### Установка .NET SDK

```bash
# Скачать и запустить скрипт установки .NET
curl -sSL https://dot.net/v1/dotnet-install.sh | bash

# Добавить в PATH
export DOTNET_ROOT="$HOME/.dotnet"
export PATH="$PATH:$DOTNET_ROOT"
```

Или следуйте официальной инструкции: https://dotnet.microsoft.com/download

### Глобальная установка (опционально)

После установки скрипт автоматически создаст symlink в `/usr/local/bin/deploy`.

Или вручную:

```bash
# Создать symlink
sudo ln -s "$(pwd)/deploy.sh" /usr/local/bin/deploy

# Проверка
deploy --version
```

Или добавьте алиас в `~/.bashrc`:

```bash
echo "alias deploy='$(pwd)/deploy.sh'" >> ~/.bashrc
source ~/.bashrc
```

## 📖 Использование

### Быстрый старт

```bash
./deploy.sh -U user -H 192.168.1.100 -p 22 \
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
./deploy.sh -U admin -H example.com -p 22 \
    -D MyApp \
    -d /opt/myapp \
    -s myapp
```

#### Деплой с указанием окружения

```bash
./deploy.sh -U admin -H example.com -p 22 \
    -D MyApp \
    -d /opt/myapp \
    -s myapp \
    -e production
```

#### Деплой с регионом

```bash
./deploy.sh -U admin -H example.com -p 22 \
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
├── logs/              # Логи операций
│   ├── publish.log
│   ├── archivate.log
│   ├── upload.log
│   ├── deploy.log
│   ├── backup.log
│   ├── restore.log
│   └── worktree.log
└── <project>/         # Ваш .NET проект
    ├── MyApp.csproj
    ├── Program.cs
    └── bin/
        └── app.zip    # Созданный архив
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

Все операции логируются в `logs/`:

```bash
# Просмотр последнего деплоя
tail -f logs/deploy.log

# Просмотр всех логов
ls -la logs/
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

*Версия документации: 1.2.0 | Последнее обновление: 2026-02-24*
