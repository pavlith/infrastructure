# Cloud-init

`ubuntu-26.04.yaml` — шаблон первичного запуска с пользователем `ubuntu`. Подставьте публичный SSH-ключ через `task cloud-init:render SSH_PUBLIC_KEY=путь/к/ключу.pub` и передайте полученный `state/ubuntu-26.04.yaml` в `task cloud:plan` через `CLOUD_INIT`. [Развёртывание нового VPS](../docs/DEPLOYMENT.md)
