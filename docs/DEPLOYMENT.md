# Развёртывание нового VPS

## Подготовка и создание

Команды выполняются из корня репозитория в ветке `dev`. Экспортируйте публичный ключ OpenSSH из 1Password в файл `.pub`. Зарегистрируйте его в Timeweb и найдите его `SSH_KEY_ID` через `task cloud:keys`. Укажите ID исходного VPS и выбранного ключа вместо приведённых значений.

```sh
task cloud-init:render SSH_PUBLIC_KEY="$HOME/.ssh/timeweb.pub"
task cloud-init:check CLOUD_INIT=state/ubuntu-26.04.yaml
task cloud:plan SOURCE_ID=123456 NAME=dev-01 HOSTNAME=dev-01 SSH_KEY_ID=1234 CLOUD_INIT=state/ubuntu-26.04.yaml
task cloud:create PLAN=state/server-plan.json
```

Сверьте образ, параметры, регион и стоимость перед интерактивным подтверждением `create dev-01`. Из результата возьмите **новый** ID и публичный IPv4. Если адрес ещё не назначен, используйте `task cloud:info SERVER_ID=<новый-ID>` или панель Timeweb. План хранит SHA-256 подготовленного Cloud-init. Изменение файла требует нового плана. [Параметры плана](PROVISIONING.md)

Cloud-init явно указывает ключ для `ubuntu`, создаёт пользователя с `sudo -n` и подготавливает Python. Зарегистрированный ключ также передаётся Timeweb отдельным параметром создания. Конфигурация сохраняет доступ по ключу на этапе запуска. Ansible ограничивает парольный, интерактивный и прямой root-вход после свежего SSH-подключения под `ubuntu` и подтверждения `sudo -n`. [Cloud-init в Timeweb](https://timeweb.cloud/docs/cloud-servers/manage-servers/cloud-init)

## Проверка SSH и inventory

В доверенной веб-консоли **нового** VPS дождитесь завершения Cloud-init и получите отпечаток ключа сервера.

```sh
cloud-init status --wait
sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

Если исходный пароль `root` отклонён, проверьте журнал загрузки в серийной консоли. Если Cloud-init вывел блок `SSH HOST KEY FINGERPRINTS`, используйте строку `ED25519`. Timeweb предупреждает, что сценарий Cloud-init, который создаёт пользователя, может сделать исходный пароль `root` недействительным. [Серийная консоль Timeweb](https://timeweb.cloud/docs/cloud-servers/manage-servers/console) · [Cloud-init в Timeweb](https://timeweb.cloud/docs/cloud-servers/manage-servers/cloud-init)

Локально подставьте новый IPv4 и получите ключ-кандидат. Команды переменных ниже рассчитаны на Bash.

```bash
NEW_IP=192.0.2.10
NEW_ID=222222
mkdir -p state
ssh-keyscan -t ed25519 "$NEW_IP" > state/dev-01.hostkey
ssh-keygen -lf state/dev-01.hostkey
```

Сравните отпечаток SHA-256 с консолью. Только при точном совпадении добавьте проверенный ключ и продолжите. При смене ключа ранее известного адреса разберитесь с существующей записью `known_hosts` перед подключением.

```bash
install -d -m 700 ~/.ssh
cat state/dev-01.hostkey >> ~/.ssh/known_hosts
task inventory:generate SERVER_ID="$NEW_ID" INVENTORY=inventory/hosts.dev-01.yml PROFILE=full
task inventory:check INVENTORY=inventory/hosts.dev-01.yml
task ansible:ping INVENTORY=inventory/hosts.dev-01.yml TARGET="vps_$NEW_ID"
task provision:check INVENTORY=inventory/hosts.dev-01.yml TARGET="vps_$NEW_ID"
task provision INVENTORY=inventory/hosts.dev-01.yml TARGET="vps_$NEW_ID"
task verify INVENTORY=inventory/hosts.dev-01.yml TARGET="vps_$NEW_ID"
```

`inventory:generate` читает выбранный ID через Timeweb CLI и требует один публичный IPv4. Перед применением playbook проверьте, что inventory содержит ожидаемый ID и адрес. При ошибке входа сверяйте статус Cloud-init и наличие нужного ключа в `~ubuntu/.ssh/authorized_keys`. В живом развёртывании ключ, привязанный к уже созданному VPS в панели, не появился в `authorized_keys` пользователя `ubuntu`. Рабочий доступ обеспечил ключ из Cloud-init.

`provision:check` подключается к VPS в Ansible check mode. Он пропускает загрузки архивов, сторонние APT-репозитории, операции UFW и пользовательские установки npm. Поддержка check mode зависит от модуля и не гарантирует отсутствия побочных эффектов.

После `task verify` проверьте новый SSH-вход с `sudo -n true`, слушающие порты через `sudo ss -lntup`, свободную память и диск через `free -h` и `df -h /`, а также сбои служб через `systemctl --failed`. При выключенном веб-профиле Caddy слушает локальный порт `2019/tcp`, а порты `80/tcp` и `443/tcp` остаются свободны. На проверенном образе Timeweb штатный агент Zabbix слушал `10050/tcp`. UFW разрешал из сети только SSH.

Для проверки идемпотентности один раз повторите `task provision` с теми же `INVENTORY` и `TARGET`. На Stage 08 повторный прогон завершился с `changed=0`, `unreachable=0` и `failed=0`.

## Профили и настройки

| Профиль | Состав |
| --- | --- |
| `base` | Системные пакеты, локаль, часовой пояс, защита SSH, UFW и обновления безопасности |
| `dev` | `base` плюс Fish, Git, Go, Node.js LTS, npm, pnpm, Bun и Go Task |
| `full` | `dev` плюс Docker, Caddy и Codex CLI |

Для всех удалённых команд обязательны локальный `INVENTORY` и точный `TARGET`. Команды `provision:base`, `provision:dev`, `provision:docker`, `provision:caddy` и `provision:codex` запускают соответствующие Ansible tags. Для частичного запуска сначала примените базу. Запуск Caddy также применяет настройки UFW и SSH, а запуск Codex подготавливает Node.js и пользовательские каталоги.

Переопределяйте переменные в локальном inventory или файлах `inventory/group_vars/` для выбранных групп. Значения по умолчанию находятся в `ansible/roles/*/defaults/main.yml`. Для новой версии Go, Node.js или Task укажите версию и SHA-256 нужной архитектуры. Fish, Docker и Caddy устанавливаются пакетами APT. Для фиксации версий Docker и Caddy укажите `пакет=версия` в `docker_packages` и `caddy_package`. [Go](https://go.dev/dl/) · [Node.js](https://nodejs.org/dist/index.json) · [Task](https://taskfile.dev/docs/installation) · [Docker](https://docs.docker.com/engine/install/ubuntu/) · [Caddy](https://caddyserver.com/docs/install)

```yaml
system_timezone: Europe/Moscow
system_locale: en_US.UTF-8
git_user_name: "Your Name"
git_user_email: "you@example.net"
docker_user_in_group: false
security_web_enabled: false
system_lxd_enabled: false
```

При `docker_user_in_group: true` пользователь получает доступ к сокету Docker с полномочиями, сопоставимыми с root. Переподключитесь после изменения группы. По умолчанию используйте `sudo docker`. При публикации контейнерных портов для Caddy привязывайте их к `127.0.0.1`, поскольку Docker обрабатывает опубликованные порты до правил UFW. [Сетевые ограничения Docker](https://docs.docker.com/engine/install/ubuntu/#firewall-limitations)

Caddy в `full` запускается с локальным административным сокетом TCP и пустой конфигурацией сайтов. Для будущего приложения включите `security_web_enabled: true`, добавьте DNS-записи для своего домена и подготовьте файл `.caddy` в `/etc/caddy/sites.d/` или задайте содержимое сайта в `caddy_sites` как отображение имени файла в текст. Блок сайта с вашим доменом и директивой `reverse_proxy 127.0.0.1:8080` включит автоматический HTTPS после появления доступного DNS и портов 80/443. Применяйте изменения через `task provision:caddy` с указанием цели. Для ручных файлов Caddy используйте `sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile && sudo systemctl reload caddy`. [Automatic HTTPS](https://caddyserver.com/docs/automatic-https)

## VS Code и Codex

После сверки отпечатка добавьте локальный профиль `~/.ssh/config` и подставьте новый IPv4.

```sshconfig
Host dev-01
    HostName 192.0.2.10
    User ubuntu
    IdentityAgent ~/.1password/agent.sock
    IdentityFile ~/.ssh/timeweb.pub
    IdentitiesOnly yes
    StrictHostKeyChecking yes
    ForwardAgent no
```

Выберите `Remote-SSH: Connect to Host` → `dev-01`, откройте `~/work` и запустите встроенный терминал. В профилях `dev` и `full` Fish становится login shell и настраивает PATH. OpenSSH сохраняет возможность туннелирования для VS Code. Для GitHub включайте forwarding только для доверенного сервера, например отдельным подключением `ssh -A dev-01`. [Требования VS Code к Linux](https://code.visualstudio.com/docs/remote/linux)

На новом VPS под `ubuntu` запустите `codex login --device-auth`. Если требуется, включите вход по коду устройства в настройках безопасности ChatGPT или настройках рабочего пространства. Откройте показанный URL на своей машине, войдите в аккаунт с подпиской ChatGPT и введите одноразовый код. Альтернативный вариант использует локальный SSH-туннель `ssh -L 1455:localhost:1455 dev-01` и обычный `codex login` внутри сессии. [Установка Codex CLI](https://github.com/openai/codex) · [Авторизация Codex](https://learn.chatgpt.com/docs/auth#login-on-headless-devices)
