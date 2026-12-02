# Infrastructure

Автоматизация создания, настройки и обслуживания VPS Timeweb Cloud с Ubuntu Server 26.04 LTS с управляющей рабочей машины.

Go Task запускает операции проекта. Timeweb Cloud CLI (`twc`) управляет ресурсами, Cloud-init выполняет первичную инициализацию, Ansible поддерживает состояние ОС. 1Password хранит секреты и обслуживает SSH-agent. GitHub хранит конфигурацию, а Notion — руководство и результаты фактических проверок.

## Требования

- Go Task, Git и OpenSSH на управляющей машине.
- Ansible Core. Проверено с 2.22.1 и Python 3.14.8 из окружения pipx.
- Timeweb CLI и 1Password CLI для диагностики полного набора инструментов и будущих облачных операций. Проверено с `twc` 2.15.5.
- 1Password Desktop с SSH-agent на `~/.1password/agent.sock` для будущих SSH-подключений.

Команды Task можно запускать из Bash и Fish.

## Быстрый старт

Из корня репозитория в ветке `dev` запустите:

```sh
task
task doctor
task check
```

Проверки используют только `inventory/hosts.example.yml`. В примере есть группы `web` и `development` с адресами в домене `.invalid`. В playbook цель задаётся переменной `target` как имя хоста или группы. Проверка синтаксиса использует группу `web`. Реальный inventory следует хранить локально, например в исключённом из Git файле `inventory/hosts.local.yml`.

| Команда | Действие |
| --- | --- |
| `task`, `task help` | Показать доступные операции |
| `task doctor` | Проверить наличие инструментов в `PATH` |
| `task versions` | Показать версии основных инструментов |
| `task check` | Проверить пример inventory и синтаксис playbook |
| `task ansible:syntax` | Проверить синтаксис playbook |
| `task inventory:check` | Разобрать пример YAML inventory и показать дерево групп |

## Структура

- `Taskfile.yml` и `tasks/` — общие команды и модули Ansible и inventory.
- `ansible/` — конфигурация, базовый playbook, зависимости и описание будущих ролей.
- `inventory/` — пример групп серверов и общие переменные.
- `cloud-init/` и `scripts/` — правила размещения файлов следующих этапов.
- `docs/` — [архитектура](docs/ARCHITECTURE.md), [безопасность](docs/SECURITY.md) и [дорожная карта](docs/ROADMAP.md).

## Статус

Stage 01 завершён. Доступны локальная диагностика и проверки Ansible. Интеграция `twc` запланирована на Stage 02, Cloud-init и настройка ОС — на Stage 03.

[Руководство по VPS в Notion](https://app.notion.com/p/42a33c766bd3816ebacec06309c0df06) · [Timeweb Cloud CLI и автоматизация в Notion](https://app.notion.com/p/42a33c766bd38157ac20d1f2133a1512)
