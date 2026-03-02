#!/usr/bin/env bash

# Цвета (корректное определение ESC)
GREEN=$'\033[0;32m'
RED=$'\033[0;31m'
NC=$'\033[0m'

# Символы спиннера
SPINNER_CHARS=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')

# Отрисовка прогрессбара
draw_progress_bar() {
    local percent=$1
    local width=20
    local filled
    if (( percent >= 100 )); then
        filled=$width
    else
        filled=$(( percent * width / 100 ))
    fi
    local empty=$(( width - filled ))
    local bar=""
    for ((i=0; i<filled; i++)); do bar+="█"; done
    for ((i=0; i<empty; i++)); do bar+="░"; done
    printf "%s %3d%%" "$bar" "$percent"
}

# Запуск этапа
run_stage() {
    local stage_name="$1"
    local stage_func="$2"

    # Создаём именованный канал для связи с фоновой задачей
    local pipe_dir=$(mktemp -d)
    local pipe="$pipe_dir/output"
    mkfifo "$pipe"

    # Запускаем задачу в фоне, её stdout идёт в канал
    (
        # Функции обратного вызова, доступные внутри задачи
        update_progress() {
            local current=$1
            local total=$2
            local percent=$(( current * 100 / total ))
            echo "PROGRESS:$percent"
        }
        run_substage() {
            local message="$1"
            echo "SUBSTAGE:$message"
        }
        # Выполняем пользовательскую функцию
        $stage_func
    ) > "$pipe" &
    local task_pid=$!

    # Открываем канал на чтение
    exec 3< "$pipe"

    # Состояние
    local substages_count=0      # количество выведенных подэтапов
    local current_progress=0     # текущий прогресс
    local i=0                    # индекс спиннера

    # Выводим начальную строку этапа с переводом строки, чтобы курсор перешёл на следующую строку
    spinner_char="${SPINNER_CHARS[0]}"
    progress_bar=$(draw_progress_bar 0)
    printf "%s %s %s\n" "$spinner_char" "$stage_name" "$progress_bar"
    # Теперь курсор в начале строки под этапом (первая пустая строка для подэтапов)

    # Основной цикл обработки сообщений из канала
    while true; do
        # Проверяем, жива ли задача
        if ! kill -0 "$task_pid" 2>/dev/null; then
            # Задача завершена, дочитываем остаток сообщений
            while read -t 0.1 -r line <&3; do
                case "$line" in
                    PROGRESS:*) current_progress="${line#PROGRESS:}" ;;
                    SUBSTAGE:*)
                        # Выводим подэтап с буллитом и переводом строки, затем возврат каретки
                        printf "  • %s\n\r" "${line#SUBSTAGE:}"
                        ((substages_count++))
                        ;;
                esac
            done
            break
        fi

        # Пытаемся прочитать сообщение (с таймаутом 0.1 сек)
        if read -t 0.1 -r line <&3; then
            case "$line" in
                PROGRESS:*)
                    current_progress="${line#PROGRESS:}"
                    ;;
                SUBSTAGE:*)
                    # Выводим подэтап с буллитом и переводом строки, затем возврат каретки
                    printf "  • %s\n\r" "${line#SUBSTAGE:}"
                    ((substages_count++))
                    ;;
            esac
        fi

        # Обновляем строку этапа с текущим спиннером и прогрессом
        # Поднимаемся на (substages_count + 1) строк вверх (строку этапа + все подэтапы)
        if [[ $substages_count -ge 0 ]]; then
            printf "\033[%dA" "$((substages_count + 1))"
        fi
        # Переходим в начало строки
        printf "\r"
        # Печатаем обновлённую строку этапа (без перевода строки) поверх старой
        spinner_char="${SPINNER_CHARS[$i]}"
        progress_bar=$(draw_progress_bar "$current_progress")
        printf "%s %s %s" "$spinner_char" "$stage_name" "$progress_bar"
        # Очищаем хвост строки на случай, если новая строка короче старой
        printf "\033[K"
        # Опускаемся обратно вниз на то же количество строк
        if [[ $substages_count -ge 0 ]]; then
            printf "\033[%dB" "$((substages_count + 1))"
        fi
        # Возвращаем каретку в начало текущей строки (последней строки подэтапов)
        printf "\r"

        # Следующий символ спиннера
        i=$(( (i + 1) % ${#SPINNER_CHARS[@]} ))
    done

    # Закрываем дескриптор канала
    exec 3<&-

    # Ждём завершения задачи и получаем код возврата
    wait "$task_pid"
    local exit_code=$?

    # Финальный символ (галочка/крестик)
    if [[ $exit_code -eq 0 ]]; then
        result_symbol="${GREEN}✓${NC}"
    else
        result_symbol="${RED}✗${NC}"
    fi

    # Финальное обновление строки этапа: заменяем спиннер на символ результата
    printf "\033[%dA" "$((substages_count + 1))"
    printf "\r"
    progress_bar=$(draw_progress_bar "$current_progress")
    printf "%s %s %s" "$result_symbol" "$stage_name" "$progress_bar"
    printf "\033[K"
    printf "\033[%dB" "$((substages_count + 1))"
    printf "\r\n"  # Переводим строку, чтобы отделить следующий вывод

    # Удаляем временную директорию
    rm -rf "$pipe_dir"
    return $exit_code
}

# Пример задачи деплоя
deploy_task() {
    run_substage "Подготовка окружения"
    sleep 1
    update_progress 10 100

    run_substage "Копирование файлов"
    sleep 2
    update_progress 30 100

    run_substage "Установка зависимостей"
    sleep 3
    update_progress 70 100

    run_substage "Запуск сервисов"
    sleep 2
    update_progress 100 100
}

# Запуск этапа
run_stage "Деплой приложения" deploy_task

# Итоговое сообщение
if [[ $? -eq 0 ]]; then
    echo "  Деплой успешно завершён"
else
    echo "  Деплой завершился с ошибкой"
fi