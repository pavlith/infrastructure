# Infrastructure

Автоматизация создания и обслуживания независимых VPS Timeweb Cloud с чистой Ubuntu Server 26.04 LTS. Исходный VPS можно использовать как шаблон облачных параметров.

Go Task запускает операции проекта. Timeweb Cloud CLI (`twc`) управляет ресурсами, Cloud-init выполняет первичную инициализацию, Ansible поддерживает состояние ОС. 1Password хранит секреты и обслуживает SSH-agent. GitHub хранит конфигурацию, а Notion — руководство и результаты фактических проверок.

## Требования

- Go Task, Git и OpenSSH на управляющей машине.
- Ansible Core. Проверено с 2.22.1 и Python 3.14.8 из окружения pipx.
- Bash 4.4+, `jq` и утилиты Ubuntu, включая `script` и `setsid` из util-linux для локальных проверок.
- Timeweb CLI и 1Password CLI с настроенной интеграцией 1Password Desktop. Проверено с `twc` 2.15.5.
- 1Password Desktop с SSH-agent на `~/.1password/agent.sock` для будущих SSH-подключений.

Команды Task можно запускать из Bash и Fish.

## Быстрый старт

Из корня репозитория в ветке `dev` запустите:

```sh
task
task doctor
task check
```

Проверки Ansible используют `inventory/hosts.example.yml` с группами `web` и `development` и адресами в домене `.invalid`. В playbook цель задаётся переменной `target` как имя хоста или группы. Проверка синтаксиса использует группу `web`. Реальный inventory следует хранить локально, например в исключённом из Git файле `inventory/hosts.local.yml`. Проверки Timeweb в `task check` используют заглушки и работают без сети и разблокировки 1Password.

Для просмотра ресурсов Timeweb запустите `task cloud:doctor`, затем `task cloud:auth` и `task cloud:list`. Настройка и полный список команд описаны в [руководстве по Timeweb](docs/TIMEWEB.md).

Для подготовки нового VPS укажите исходный сервер в `task cloud:plan SOURCE_ID=123456 NAME=dev-01`, где `123456` — пример ID. План сохраняется в `state/server-plan.json`. Выбор тарифа, параметры и порядок интерактивного создания описаны в [руководстве по созданию VPS](docs/PROVISIONING.md).

| Команда | Действие |
| --- | --- |
| `task`, `task help` | Показать доступные операции |
| `task doctor` | Проверить наличие инструментов в `PATH` |
| `task versions` | Показать версии основных инструментов |
| `task check` | Запустить локальные проверки Ansible и интеграции Timeweb |
| `task ansible:syntax` | Проверить синтаксис playbook |
| `task inventory:check` | Разобрать пример YAML inventory и показать дерево групп |
| `task cloud:doctor`, `task cloud:check` | Проверить настройку Timeweb и работу интеграции локально |
| `task cloud:auth`, `task cloud:list` | Проверить авторизацию и просмотреть серверы Timeweb |
| `task cloud:regions`, `task cloud:template` | Получить доступные регионы и параметры указанного VPS |
| `task cloud:plan`, `task cloud:create` | Сохранить план и создать VPS после интерактивного подтверждения |

## Структура

- `Taskfile.yml` и `tasks/` — общие команды и модули Ansible, inventory и Timeweb.
- `ansible/` — конфигурация, базовый playbook, зависимости и описание будущих ролей.
- `inventory/` — пример групп серверов и общие переменные.
- `cloud-init/` — правила размещения конфигураций первичной инициализации.
- `scripts/` — запуск разрешённых команд `twc`, подбор конфигурации и локальные проверки.
- `config/` — пример пользовательской конфигурации. Каталог `state/` создаётся при сохранении локальных планов.
- `docs/` — [архитектура](docs/ARCHITECTURE.md), [безопасность](docs/SECURITY.md), [дорожная карта](docs/ROADMAP.md), [команды Timeweb](docs/TIMEWEB.md) и [создание VPS](docs/PROVISIONING.md).

## Статус

Stage 03 завершён. Шаблон и планы проверены через API. Создание проверено локально с заглушками. Cloud-init и базовая настройка ОС запланированы на Stage 04, развёртывание нового VPS — на Stage 09.

[Руководство по VPS в Notion](https://app.notion.com/p/42a33c766bd3816ebacec06309c0df06) · [Timeweb Cloud CLI и автоматизация в Notion](https://app.notion.com/p/42a33c766bd38157ac20d1f2133a1512)
