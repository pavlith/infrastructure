# 3X-UI и Xray на Timeweb Cloud

## Архитектура

| Узел | Публичный вход | Внутренний адрес на VPS |
| --- | --- | --- |
| Панель 3X-UI | `https://cp.pavlith.online/` | `127.0.0.1:2053/tcp` |
| Xray, WebSocket | `v.pavlith.online:443`, VLESS + TLS, путь `/vless-ws` | `127.0.0.1:10000/tcp` |
| Xray, XHTTP | `v.pavlith.online:443`, VLESS + TLS, путь `/vless-xhttp`, режим `packet-up` | `127.0.0.1:10001/tcp` |

Caddy ведёт два виртуальных хоста и автоматически выпускает и обновляет сертификаты. На HTTP оба хоста отвечают 404 за исключением запросов ACME. На клиентском домене Caddy пересылает запросы WebSocket и XHTTP по отдельным путям. TLS завершается в Caddy, внутренние соединения идут по loopback на соответствующие порты.

Compose использует отдельный bridge. Публикация портов ограничена loopback и требует Docker Engine 28 или новее. Контейнер запускается без дополнительных Linux capabilities и с `no-new-privileges`. UFW разрешает публичные SSH, 80/tcp и 443/tcp. HTTP/3 отключён в Caddy при включённом 3X-UI. [Руководство Docker по публикации портов](https://docs.docker.com/engine/network/port-publishing/)

## DNS и установка

На управляющей машине нужны `dig`, `jq`, `twc`, Ansible и доступ к 1Password. Получите ID и публичный IPv4 из локального состояния и Timeweb. Укажите точный локальный inventory и цель Ansible согласно [руководству по развёртыванию](DEPLOYMENT.md).

```bash
DOMAIN=pavlith.online
SERVER_ID=222222 # Замените на ID нового VPS
task dns:list DOMAIN="$DOMAIN"
task dns:plan DOMAIN="$DOMAIN" SERVER_ID="$SERVER_ID"
task dns:apply DOMAIN="$DOMAIN" SERVER_ID="$SERVER_ID"
task dns:verify DOMAIN="$DOMAIN" SERVER_ID="$SERVER_ID"
```

Команды управляют A-записями `cp` и `v` и сверяют записи через API Timeweb и делегированные NS. Новые записи получают TTL 300. Для замены единственной конфликтующей A-записи нужен ввод точного имени и нового IP. При AAAA, CNAME или нескольких A согласуйте изменение отдельно в Timeweb. Для AAAA сверяйте публичные IPv6 в API и глобальный адрес на VPS через `ip -6 -br addr`. [Команды DNS в Timeweb](TIMEWEB.md#dns-для-3x-ui)

Задайте параметры выбранного VPS в игнорируемом Git inventory. На новом VPS включайте `three_x_ui_xhttp_enabled` после создания XHTTP inbound. Первый прогон Ansible подготовит панель и базовый WebSocket. Сверьте подсети Docker перед применением. При пересечении с действующими сетями задайте свободную подсеть через `three_x_ui_bridge_subnet` и соответствующий `three_x_ui_bridge_gateway` до первой установки.

```yaml
security_web_enabled: true
three_x_ui_enabled: true
three_x_ui_version: v3.12.0
three_x_ui_panel_domain: cp.pavlith.online
three_x_ui_client_domain: v.pavlith.online
three_x_ui_panel_port: 2053
three_x_ui_panel_base_path: /
three_x_ui_data_dir: /opt/3x-ui
```

```bash
INVENTORY=inventory/hosts.proxy-01.yml
TARGET="vps_$SERVER_ID"
task provision:3x-ui INVENTORY="$INVENTORY" TARGET="$TARGET"
task 3x-ui:status INVENTORY="$INVENTORY" TARGET="$TARGET"
task 3x-ui:verify INVENTORY="$INVENTORY" TARGET="$TARGET"
```

Сначала роль создаёт учётную запись официальным CLI. Затем роль настраивает панель и создаёт один inbound и одного тестового клиента через API. После этого Caddy публикует два сайта. Повторный запуск применяет Compose и Caddy, используя существующую SQLite и маркер завершённой инициализации.

## Доступ к панели и клиентам

Для новой установки роль генерирует индивидуальный путь, если `three_x_ui_panel_base_path` пуст. Значение `/` открывает страницу входа по корневому HTTPS-адресу. На уже установленной панели сначала поменяйте `Web Base Path` в её настройках и перезапустите панель, затем укажите выбранный режим в inventory и обновите URL в 1Password.

Для `proxy-01` откройте запись `proxy-01 3X-UI` в 1Password Personal. В ней сохранены HTTPS URL, логин, пароль и TOTP. Панель ограничивает попытки входа встроенным limiter. Сессия действует 60 минут. Caddy добавляет сессионной cookie атрибут `Secure`, а панель задаёт `HttpOnly` и `SameSite=Lax`. 3X-UI доверяет forwarded-заголовкам только от шлюза своего Docker bridge. Caddy подставляет фактический адрес соединения в `X-Real-IP`. [Документация 3X-UI по настройкам панели](https://github.com/MHSanaei/3x-ui/blob/v3.12.0/docs/content/docs/en/config/panel.mdx)

На новой установке исходные данные хранятся в `state/3x-ui/<TARGET>.json` с правами `0600`. После успешной инициализации перенесите поля `panel_url`, `username` и `password` в запись Login через локальный интерфейс 1Password. Для первого клиента сохраните приватную ссылку, скопированную из панели, в отдельную запись. Включите TOTP в настройках безопасности панели, сохраните его в менеджере паролей и проверьте вход в новой сессии. После сверки записей удалите локальные копии паролей и клиентских ссылок. Для индекса полного URL используйте отдельный файл с правами `0600`. При ограниченных правах CLI владелец выполняет перенос в приложении 1Password на управляющем компьютере.

Для `proxy-01` приватная тестовая ссылка находится в записи `proxy-01 Xray` в 1Password Personal. Импортируйте её в клиент с поддержкой VLESS, WebSocket и TLS. Для следующих клиентов используйте ссылки из панели. Объект Host задаёт SNI, адрес `v.pavlith.online` и порт 443. Подписки отключены. `task 3x-ui:verify` проверяет TLS, переключение на WebSocket и ответ маршрута XHTTP без клиентских данных. Для проверки клиентской авторизации выполните внешний HTTPS-запрос через локальный SOCKS-порт импортированного профиля и сверьте исходящий IP с IPv4 VPS.

## Подключение на Android

В 1Password Personal запись `proxy-01 Android test` содержит два профиля одной учётной записи `android-test`. Импортируйте ссылку XHTTP из поля `password` в [v2rayNG для Android](https://github.com/2dust/v2rayNG/releases/latest). Для отдельной проверки альтернативного транспорта импортируйте поле WebSocket. Обе ссылки используют порт 443 и проверку сертификата домена `v.pavlith.online`.

На XHTTP используйте `packet-up` с ALPN `h2` на стороне клиента. Caddy пересылает GET и POST на внутренний XHTTP inbound с немедленной отправкой ответа клиенту. Чтобы воспроизвести конфигурацию, добавьте в панели VLESS inbound на порту 10001 с транспортом XHTTP, этим режимом, путём `/vless-xhttp` и Security `none`. Для его объекта Host задайте внешний домен, порт 443, TLS, SNI `v.pavlith.online` и ALPN `h2`. После этого задайте `three_x_ui_xhttp_enabled: true` в inventory и примените `task provision:3x-ui`. [Описание XHTTP в Xray](https://github.com/XTLS/Xray-core/discussions/4113)

Для проверки на телефоне импортируйте один профиль, запустите VPN и откройте HTTPS-сайт проверки IP через Wi-Fi и мобильную сеть по отдельности. Ожидается публичный IPv4 VPS. Доступность транспорта зависит от маршрута конкретного оператора.

## Обновление

В Xray 26.11.9 WebSocket работает и отмечен как устаревающий транспорт. Перед обновлением проверяйте его поддержку в целевой версии Xray.

1. Сделайте снимок SQLite и сохраните его копию в зашифрованном хранилище вне VPS.
2. Проверьте релиз, совместимость API и замечания к миграции. Задайте конкретный тег в `three_x_ui_version` и примените `task provision:3x-ui`.
3. Проверьте версии, HTTPS-вход и реальный клиентский запрос. При необходимости отката используйте предыдущий образ и соответствующий ему снимок базы. [Релизы 3X-UI](https://github.com/MHSanaei/3x-ui/releases)

## Резервное копирование и восстановление

```bash
task 3x-ui:backup INVENTORY="$INVENTORY" TARGET="$TARGET"
```

Команда использует SQLite Backup API на работающей базе, проверяет `PRAGMA quick_check` и сохраняет файл с правами `0600` в `/opt/3x-ui/backup/`. Снимок содержит настройки панели, TOTP и клиентские секреты. Храните его отдельно от Git. Сохраните также права доступа и параметры inventory для восстановления.

На том же VPS остановите сервис командой `sudo docker compose --project-directory /opt/3x-ui stop 3xui`. Переместите текущий каталог `/opt/3x-ui/db` целиком в защищённый каталог, чтобы сохранить исходную базу вместе с её WAL/SHM. Создайте новый `db` с правами `0700` и установите проверенный снимок как `db/x-ui.db`, владелец root и права `0600`. Сохраните `/opt/3x-ui/.bootstrap` и запустите `task provision:3x-ui` с совместимой версией. После восстановления повторите вход и клиентскую проверку. Для нового VPS сначала подготовьте ту же сетевую конфигурацию и перенесите завершённый маркер вместе со снимком до запуска роли.

## Диагностика

| Симптом | Проверка |
| --- | --- |
| Сертификат ещё не выдан | `task dns:verify`, публичные 80 и 443, затем журнал `sudo journalctl -u caddy` |
| Корень панели отвечает 404 | Сверьте адрес из 1Password и режим `three_x_ui_panel_base_path` в inventory |
| Ссылка ведёт на внутренний порт | Проверьте объект Host для inbound и сгенерируйте новую ссылку |
| WebSocket отвечает 404 | Сверьте путь и заголовки переключения протокола с клиентской конфигурацией |
| WebSocket работает, HTTPS через прокси не проходит | Проверьте клиента, SNI, доверие к CA и сетевой маршрут. Определяйте доступность портов вне VPN, если VPN отвечает на TCP-соединения самостоятельно |
| Роль остановилась на незавершённой инициализации | Проверьте вывод роли и состояние `/opt/3x-ui/.bootstrap`. Прерванный CLI требует проверки базы, прежде чем решать, продолжать инициализацию или восстанавливать снимок |
