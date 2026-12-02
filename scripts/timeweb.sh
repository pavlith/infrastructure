#!/usr/bin/env bash
set +x
set -euo pipefail

fail() {
  printf '%s\n' "$1" >&2
  exit "${2:-1}"
}

timeweb_setup() {
  local tool reference_pattern
  for tool in twc op jq; do
    command -v "$tool" >/dev/null || fail "Установите $tool и добавьте его в PATH."
  done

  reference=${TIMEWEB_TOKEN_REF-op://Personal/Timeweb Cloud/credential}
  reference_pattern='^op://[^/?#[:cntrl:]]+/[^/?#[:cntrl:]]+/([^/?#[:cntrl:]]+/)?[^/?#[:cntrl:]]+$'
  [[ $reference =~ $reference_pattern ]] ||
    fail 'TIMEWEB_TOKEN_REF должен содержать ссылку op://хранилище/запись/поле или op://хранилище/запись/секция/поле.' 2

  twc_config="$HOME/.twcrc"
  [[ -f $twc_config && -r $twc_config ]] ||
    fail 'Нужен читаемый ~/.twcrc. Если файла нет, создайте его командой (umask 077; set -C; printf "[default]\n" > ~/.twcrc).'
  grep -Eq '^[[:space:]]*\[default\][[:space:]]*(#.*)?$' "$twc_config" ||
    fail 'Добавьте секцию [default] в ~/.twcrc. Токен храните в 1Password.'

  # Используем API по умолчанию и исключаем подробное логирование клиента.
  unset TWC_TOKEN TWC_ENDPOINT TWC_DEBUG TWC_LOG TWC_CONFIG_FILE TWC_PROFILE OP_DEBUG
}

timeweb_request() {
  local output=$1 status
  shift
  if response=$(TWC_TOKEN="$reference" op run --cache=false -- twc "$@" \
      --config "$twc_config" --profile default --output "$output" 2>&1); then
    return 0
  else
    status=$?
    case "${response,,}" in
      *unauthorized* | *'please check your api access token'*)
        fail 'Timeweb отклонил API-токен (Unauthorized). Проверьте запись и срок действия токена в 1Password.' "$status"
        ;;
      *'could not connect to server'* | *"coul'd not connect to server"* | *timeout* | *'bad gateway'* | *'service unavailable'* | *'status code: 5'*)
        fail 'API Timeweb недоступен. Проверьте сеть и повторите команду.' "$status"
        ;;
      *'[error]'* | *'1password'*)
        fail 'Ошибка 1Password. Проверьте доступ к записи, интеграцию CLI и подтверждение в приложении.' "$status"
        ;;
      *)
        fail 'Запрос Timeweb завершился ошибкой. Проверьте локальную конфигурацию и права API-токена.' "$status"
        ;;
    esac
  fi
}

timeweb_main() {
  local operation format args server_id reference twc_config output response header
  operation=${1:-}
  format=table
  case "$operation" in
    doctor)
      ;;
    auth)
      args=(server list --limit 1)
      ;;
    list | keys)
      format=${2-table}
      case "$format" in
        table | json) ;;
        *) fail 'FORMAT должен быть table или json.' 2 ;;
      esac
      if [[ $operation == list ]]; then
        args=(server list)
      else
        args=(ssh-key list)
      fi
      ;;
    info)
      server_id=${2:-}
      [[ -n $server_id ]] || fail 'Укажите SERVER_ID, например task cloud:info SERVER_ID=123456.' 2
      [[ $server_id =~ ^[1-9][0-9]*$ ]] || fail 'SERVER_ID должен быть положительным целым числом.' 2
      args=(server get "$server_id")
      ;;
    images) args=(server list-os-images) ;;
    presets) args=(server list-presets) ;;
    configurators) args=(server list-configurators) ;;
    domains) args=(domain list) ;;
    firewalls) args=(firewall group list) ;;
    *) fail 'Неизвестная операция Timeweb Cloud.' 2 ;;
  esac

  timeweb_setup
  if [[ $operation == doctor ]]; then
    twc --version
    op --version
    jq --version
    printf '%s\n' 'Локальная конфигурация twc и формат ссылки 1Password проверены.'
    exit 0
  fi

  output=default
  if [[ $operation == auth || $format == json ]]; then
    output=raw
  fi
  timeweb_request "$output" "${args[@]}"
  case "$operation:$format" in
    auth:table)
      printf '%s\n' "$response" | jq -es 'length == 1 and (.[0].servers | type == "array")' >/dev/null 2>&1 ||
        fail 'Timeweb вернул неожиданный ответ при проверке авторизации.'
      printf '%s\n' 'Авторизация Timeweb Cloud подтверждена.'
      ;;
    list:json)
      printf '%s\n' "$response" | jq -es 'select(length == 1) | .[0].servers | arrays |
        select(all(.[]; .id | type == "number")) |
        map({id, name: (.name | strings // null),
             location: (.location | strings // null), status: (.status | strings // null)})' \
        2>/dev/null || fail 'Не удалось обработать список серверов Timeweb.'
      ;;
    keys:json)
      printf '%s\n' "$response" | jq -es 'select(length == 1) | .[0].ssh_keys | arrays |
        select(all(.[]; .id | type == "number")) |
        map({id, name: (.name | strings // null),
             is_default: (.is_default | if type == "boolean" then . else null end),
             server_ids: [.used_by[]? | .id | numbers]})' \
        2>/dev/null || fail 'Не удалось обработать список SSH-ключей Timeweb.'
      ;;
    *)
      # twc может перейти к выводу полного JSON при ошибке форматирования.
      header='^(ID|FQDN)[[:blank:]]'
      [[ $response =~ $header && $response != *'Fallback to JSON.'* ]] ||
        fail 'Не удалось получить таблицу Timeweb.'
      printf '%s\n' "$response"
      ;;
  esac
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  timeweb_main "$@"
fi
