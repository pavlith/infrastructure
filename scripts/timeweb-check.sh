#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
mkdir "$sandbox/bin"
export HOME="$sandbox"
export PATH="$sandbox/bin:$PATH"
export MOCK_CALLS="$sandbox/calls"
unset TIMEWEB_TOKEN_REF TWC_TOKEN FORMAT SERVER_ID MOCK_REF MOCK_ERROR
export TWC_ENDPOINT=https://invalid.example.invalid TWC_DEBUG=1 OP_DEBUG=1

cat > "$sandbox/bin/op" <<'STUB'
#!/usr/bin/env bash
set -eu
if [[ $* == --version ]]; then
  printf '%s\n' 'op mock'
  exit 0
fi
printf '%s\n' op >> "$MOCK_CALLS"
[[ $1 == run && $2 == --cache=false && $3 == -- && $4 == twc ]]
[[ $TWC_TOKEN == "${MOCK_REF:-op://Personal/Timeweb Cloud/credential}" ]]
[[ ! -v TWC_ENDPOINT && ! -v TWC_DEBUG && ! -v OP_DEBUG ]]
if [[ ${MOCK_ERROR:-} == op ]]; then
  printf '%s\n' '[ERROR] 1Password locked: MOCK_SENSITIVE' >&2
  exit 31
fi
shift 3
exec "$@"
STUB

cat > "$sandbox/bin/twc" <<'STUB'
#!/usr/bin/env bash
set -eu
if [[ $* == --version ]]; then
  printf '%s\n' 'twc mock'
  exit 0
fi
printf '%s\n' "$*" >> "$MOCK_CALLS"
case "${MOCK_ERROR:-}" in
  unauthorized) printf '%s\n' 'Error: Unauthorized MOCK_SENSITIVE' >&2; exit 32 ;;
  network) printf '%s\n' "Error: Coul'd not connect to server: MOCK_SENSITIVE" >&2; exit 33 ;;
  cli) printf '%s\n' 'Error: MOCK_SENSITIVE' >&2; exit 34 ;;
  fallback) printf '%s\n' 'Error: Cannot represent output. Fallback to JSON.' '{"password":"MOCK_SENSITIVE"}'; exit 0 ;;
esac
case "$*" in
  'server list --limit 1 '*' --output raw' | 'server list --config '*' --output raw')
    printf '%s\n' '{"servers":[{"id":123456,"name":"example","location":"test","status":"on","root_password":"MOCK_SENSITIVE","credentials":{"token":"MOCK_SENSITIVE"}}]}'
    ;;
  'ssh-key list --config '*' --output raw')
    printf '%s\n' '{"ssh_keys":[{"id":42,"name":"example","is_default":true,"body":"MOCK_SENSITIVE","used_by":[{"id":123456,"credentials":"MOCK_SENSITIVE"}]}]}'
    ;;
  'server list --config '*' --output default' | 'ssh-key list --config '*' --output default' | \
  'server get 123456 --config '*' --output default' | 'server list-os-images --config '*' --output default' | \
  'server list-presets --config '*' --output default' | 'server list-configurators --config '*' --output default' | \
  'domain list --config '*' --output default' | 'firewall group list --config '*' --output default')
    printf '%s\n' 'ID  NAME'
    ;;
  *) exit 99 ;;
esac
STUB
chmod +x "$sandbox/bin/"{op,twc}

fail() {
  printf 'cloud:check: %s\n' "$*" >&2
  exit 1
}

check() {
  local expected=$1 status=0
  shift
  result=$("$@" 2>&1) || status=$?
  [[ $status == "$expected" ]] || fail "$* вернула $status, ожидалось $expected"
  [[ $result != *MOCK_SENSITIVE* ]] || fail 'выведены чувствительные данные'
}

check 1 task -x cloud:doctor
[[ $result == *'~/.twcrc'* ]] || fail 'отсутствует инструкция по настройке .twcrc'
printf '[default]\n' > "$HOME/.twcrc"
check 0 task -x cloud:doctor
check 2 env TIMEWEB_TOKEN_REF=MOCK_SENSITIVE task -x cloud:doctor
check 2 task -x cloud:info
[[ $result == *'Укажите SERVER_ID'* ]] || fail 'нет сообщения об обязательном SERVER_ID'
check 2 env CLOUD_SERVER_ID=123456 task -x cloud:info
for id in 0 -12 abc '123; echo MOCK_SENSITIVE'; do
  check 2 task -x cloud:info "SERVER_ID=$id"
  [[ $result == *'положительным целым числом'* ]] || fail 'нет сообщения об ошибке SERVER_ID'
done
check 2 task -x cloud:list FORMAT=raw
check 2 task -x cloud:list FORMAT=
check 2 task -x cloud:keys FORMAT=yaml
check 2 bash scripts/timeweb.sh server remove 123456
[[ ! -e $MOCK_CALLS ]] || fail 'диагностика или неверные аргументы вызвали op/twc'

for operation in list keys images presets configurators domains firewalls; do
  check 0 task -x "cloud:$operation"
  [[ $result == 'ID  NAME' ]] || fail "ожидалась таблица для $operation"
done
check 0 task -x cloud:info SERVER_ID=123456
check 0 task -x cloud:auth
[[ $result == 'Авторизация Timeweb Cloud подтверждена.' ]] || fail 'ожидалось краткое подтверждение'
check 0 env TIMEWEB_TOKEN_REF='op://Test Vault/Item/Section/field' \
  MOCK_REF='op://Test Vault/Item/Section/field' task -x cloud:list FORMAT=json
jq -e '. == [{id:123456,name:"example",location:"test",status:"on"}]' <<< "$result" >/dev/null ||
  fail 'неожиданный JSON списка серверов'
check 0 task -x cloud:keys FORMAT=json
jq -e '. == [{id:42,name:"example",is_default:true,server_ids:[123456]}]' <<< "$result" >/dev/null ||
  fail 'неожиданный JSON списка SSH-ключей'

# Сверяем все переданные команды, включая границы операций и флаги вывода.
output="--config $HOME/.twcrc --profile default --output"
diff -u - "$MOCK_CALLS" <<CALLS || fail 'неожиданные аргументы op/twc'
op
server list $output default
op
ssh-key list $output default
op
server list-os-images $output default
op
server list-presets $output default
op
server list-configurators $output default
op
domain list $output default
op
firewall group list $output default
op
server get 123456 $output default
op
server list --limit 1 $output raw
op
server list $output raw
op
ssh-key list $output raw
CALLS

check 31 env MOCK_ERROR=op task -x cloud:auth
[[ $result == *'Ошибка 1Password'* ]] || fail 'не распознана ошибка 1Password'
check 32 env MOCK_ERROR=unauthorized task -x cloud:auth
[[ $result == *Unauthorized* ]] || fail 'не распознана ошибка авторизации'
check 33 env MOCK_ERROR=network task -x cloud:auth
[[ $result == *'API Timeweb недоступен'* ]] || fail 'не распознана ошибка сети'
check 34 env MOCK_ERROR=cli task -x cloud:list FORMAT=json
check 1 env MOCK_ERROR=fallback task -x cloud:list
check 1 env MOCK_ERROR=fallback task -x cloud:list FORMAT=json

printf '%s\n' 'Локальные проверки Timeweb прошли.'
