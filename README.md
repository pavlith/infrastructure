# Infrastructure

Автоматизация создания, настройки и обслуживания VPS Timeweb Cloud с Ubuntu Server 26.04 LTS с управляющей рабочей машины.

Go Task запускает операции проекта. Timeweb Cloud CLI (`twc`) управляет ресурсами, Cloud-init выполняет первичную инициализацию, Ansible поддерживает состояние ОС. 1Password хранит секреты и обслуживает SSH-agent. GitHub хранит конфигурацию, а Notion — руководство и результаты фактических проверок.

## Требования

- Go Task, Git и OpenSSH на управляющей машине.
- Ansible Core. Проверено с 2.22.1 и Python 3.14.8 из окружения pipx.
- Bash и `jq` для интеграции Timeweb и её локальных проверок.
- Timeweb CLI и 1Password CLI с настроенной интеграцией 1Password Desktop для операций чтения. Проверено с `twc` 2.15.5.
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

## Структура

- `Taskfile.yml` и `tasks/` — общие команды и модули Ansible, inventory и Timeweb.
- `ansible/` — конфигурация, базовый playbook, зависимости и описание будущих ролей.
- `inventory/` — пример групп серверов и общие переменные.
- `cloud-init/` — правила размещения конфигураций первичной инициализации.
- `scripts/` — запуск разрешённых команд `twc` и локальная проверка интеграции.
- `docs/` — [архитектура](docs/ARCHITECTURE.md), [безопасность](docs/SECURITY.md), [дорожная карта](docs/ROADMAP.md) и [руководство по Timeweb](docs/TIMEWEB.md).

## Статус

Stage 02 завершён. Доступны локальные проверки Ansible и Timeweb, авторизация через 1Password и чтение ресурсов Timeweb Cloud. Cloud-init и настройка ОС запланированы на Stage 03.

[Руководство по VPS в Notion](https://app.notion.com/p/42a33c766bd3816ebacec06309c0df06) · [Timeweb Cloud CLI и автоматизация в Notion](https://app.notion.com/p/42a33c766bd38157ac20d1f2133a1512)
