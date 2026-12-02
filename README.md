# Infrastructure

Автоматизация создания и обслуживания независимых VPS Timeweb Cloud с чистой Ubuntu Server 26.04 LTS. Исходный VPS можно использовать как шаблон облачных параметров.

Go Task запускает операции проекта. Timeweb Cloud CLI (`twc`) управляет ресурсами, Cloud-init выполняет первичную инициализацию, Ansible поддерживает состояние ОС. 1Password хранит секреты и обслуживает SSH-agent. GitHub хранит конфигурацию, а Notion — руководство и результаты фактических проверок.

## Требования

- Go Task, Git, OpenSSH и Cloud-init CLI на управляющей машине.
- Ansible Core. Проверено с 2.22.1 и Python 3.14.8 из окружения pipx.
- Bash 4.4+, `jq` и утилиты Ubuntu, включая `script` и `setsid` из util-linux для локальных проверок.
- Timeweb CLI и 1Password CLI с настроенной интеграцией 1Password Desktop. Проверено с `twc` 2.15.5.
- 1Password Desktop с SSH-agent на `~/.1password/agent.sock` для SSH-подключений.

Команды Task можно запускать из Bash и Fish.

## Быстрый старт

Из корня репозитория в ветке `dev` запустите:

```sh
task
task doctor
task check
```

Офлайн-проверки используют пример inventory с адресами в домене `.invalid` и заглушки Timeweb. Для удалённой операции укажите игнорируемый локальный `INVENTORY` в каталоге `inventory/` и точный `TARGET` с именем хоста или группы.

[Полный процесс развёртывания нового VPS и настройки Remote SSH](docs/DEPLOYMENT.md)

Для просмотра ресурсов Timeweb запустите `task cloud:doctor`, затем `task cloud:auth` и `task cloud:list`. Настройка и полный список команд описаны в [руководстве по Timeweb](docs/TIMEWEB.md).

Для установки прокси на подготовленный VPS используйте [руководство по 3X-UI и Xray](docs/3X-UI.md).

Для подготовки нового VPS укажите исходный сервер в `task cloud:plan SOURCE_ID=123456 NAME=dev-01`, где `123456` — пример ID. План сохраняется в `state/server-plan.json`. Выбор тарифа, параметры и порядок интерактивного создания описаны в [руководстве по созданию VPS](docs/PROVISIONING.md).

| Команда | Действие |
| --- | --- |
| `task`, `task help` | Показать доступные операции |
| `task doctor` | Проверить наличие инструментов в `PATH` |
| `task versions` | Показать версии основных инструментов |
| `task check` | Запустить локальные проверки Ansible и интеграции Timeweb |
| `task cloud-init:render`, `task cloud-init:check` | Подставить публичный ключ и проверить Cloud-init |
| `task inventory:generate`, `task inventory:check` | Сформировать inventory по ID VPS и показать дерево групп |
| `task ansible:syntax`, `task ansible:ping` | Проверить синтаксис playbook или SSH и удалённый Python |
| `task provision:check`, `task provision` | Проверить профиль в check mode или применить его |
| `task provision:base`, `task provision:dev`, `task provision:docker`, `task provision:caddy`, `task provision:codex` | Запустить выбранные роли через Ansible tags |
| `task verify` | Проверить команды и сервисы выбранного профиля |
| `task cloud:doctor`, `task cloud:check` | Проверить настройку Timeweb и работу интеграции локально |
| `task cloud:auth`, `task cloud:list` | Проверить авторизацию и просмотреть серверы Timeweb |
| `task cloud:regions`, `task cloud:template` | Получить доступные регионы и параметры указанного VPS |
| `task cloud:plan`, `task cloud:create` | Сохранить план и создать VPS после интерактивного подтверждения |
| `task dns:list`, `task dns:plan`, `task dns:apply`, `task dns:verify` | Настроить и проверить DNS для панели и Xray |
| `task provision:3x-ui` | Установить опциональный 3X-UI и настроить Caddy |
| `task 3x-ui:status`, `task 3x-ui:verify`, `task 3x-ui:backup` | Проверить службы, TLS и WebSocket или сделать снимок SQLite |

## Структура

- `Taskfile.yml` и `tasks/` — общие команды и модули Ansible, inventory и Timeweb.
- `ansible/` — playbook, роли и проверка установленного окружения.
- `inventory/` — пример групп серверов и общие переменные.
- `cloud-init/` — шаблон первичной инициализации Ubuntu 26.04.
- `scripts/` — запуск разрешённых команд `twc`, подбор конфигурации и локальные проверки.
- `config/` — пример пользовательской конфигурации. Каталог `state/` создаётся при сохранении локальных планов.
- `docs/` — [архитектура](docs/ARCHITECTURE.md), [безопасность](docs/SECURITY.md), [дорожная карта](docs/ROADMAP.md), [команды Timeweb](docs/TIMEWEB.md) и [создание VPS](docs/PROVISIONING.md).

## Статус

На `proxy-01` с Ubuntu 26.04.1 LTS работают профиль `full`, 3X-UI и Xray. Caddy обслуживает панель и клиентский VLESS WebSocket на отдельных доменах. [Дорожная карта](docs/ROADMAP.md)

[Руководство по VPS в Notion](https://app.notion.com/p/42a33c766bd3816ebacec06309c0df06) · [Timeweb Cloud CLI и автоматизация в Notion](https://app.notion.com/p/42a33c766bd38157ac20d1f2133a1512)
