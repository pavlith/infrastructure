# Дорожная карта

- [x] Stage 01 — Foundation.
- [x] Stage 02 — Timeweb Cloud CLI Integration.
- [x] Stage 03 — VPS Provisioning & Templates. Каталоги и планы проверены по API, запрос создания проверен с заглушками.
- [x] Stage 04–07 — Complete Server Environment. Реализованы Cloud-init, профили Ansible, инструменты разработки, Docker, Caddy, Codex и подготовка к Remote SSH.
- [x] Stage 08 — New VPS Deployment & Verification. Профиль `full` проверен на новом VPS с Ubuntu 26.04.1 LTS. Повторный запуск Ansible завершился с `changed=0` и `failed=0`.
- [x] Stage 09 — 3X-UI, Xray и DNS Timeweb. На `proxy-01` проверены DNS, TLS, HTTPS-вход с TOTP в корне административного сайта и клиентский VLESS через XHTTP и WebSocket на публичном сайте. [Руководство](3X-UI.md)
- [ ] Stage 10 — Monitoring, Backups & Optimization.

[Последовательность развёртывания нового VPS](DEPLOYMENT.md)
