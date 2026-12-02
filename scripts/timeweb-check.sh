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
unset TIMEWEB_TOKEN_REF TWC_TOKEN FORMAT SERVER_ID MOCK_REF MOCK_ERROR MOCK_CATALOG
unset CONFIG SOURCE_ID NAME REGION CPU RAM DISK PRESET_ID CONFIGURATOR_ID SSH_KEY_ID PROJECT_ID CLOUD_INIT PLAN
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
  'server get 123456 --config '*' --output raw')
    printf '%s\n' '{"server":{"id":123456,"name":"example","location":"nl-1","availability_zone":"ams-1","preset_id":77,"cpu":1,"ram":1024,"cpu_frequency":"3.3","is_dedicated_cpu":false,"gpu":0,"disks":[{"size":999,"type":"ssd","is_system":false},{"size":15360,"type":"nvme","is_system":true}],"os":{"name":"ubuntu","version":"24.04"},"networks":[{"ip":"MOCK_SENSITIVE"}],"root_pass":"MOCK_SENSITIVE"}}'
    ;;
  'server list-presets --config '*' --output raw')
    jq -nc --arg scenario "${MOCK_CATALOG:-}" '
      {id:77,location:"nl-1",cpu:1,ram:1024,disk:15360,disk_type:"nvme",price:100,
       bandwidth:1000,cpu_frequency:"3.3",is_dedicated_cpu:false,tags:["mock"],vds_node_configuration_name:"nvme"} |
      {server_presets:[., (.id=78|.price=90), (.id=90|.location="ru-1"), (.id=91|.location="de-1"|.price=101)]} |
      .server_presets |= map(select($scenario != "archived" or .id != 77))'
    ;;
  'server list-configurators --config '*' --output raw')
    printf '%s\n' '{"server_configurators":[{"id":51,"location":"nl-1","disk_type":"nvme","cpu_frequency":"3.3","tags":["mock"],
      "requirements":{"cpu_min":1,"cpu_max":4,"cpu_step":1,"ram_min":1024,"ram_max":4096,"ram_step":1024,
      "disk_min":15360,"disk_max":40960,"disk_step":5120,"network_bandwidth_min":200,"network_bandwidth_max":1000,"network_bandwidth_step":100}}]}'
    ;;
  'server list-os-images --config '*' --output raw')
    printf '%s\n' '{"servers_os":[{"id":79,"name":"ubuntu","version":"24.04"},{"id":145,"name":"ubuntu","version":"26.04","version_codename":"example","requirements":{"disk_min":15360}}]}'
    ;;
  'project list --config '*' --output raw')
    printf '%s\n' '{"projects":[{"id":55,"password":"MOCK_SENSITIVE"}]}'
    ;;
  'server create '*)
    [[ ! -e 42 && -f twcrc && ! -v TWC_PROJECT && ! -v TWC_AVAILABILITY_ZONE ]]
    if [[ ${MOCK_CATALOG:-} == ambiguous ]]; then
      printf '%s\n' 'Error: read timeout: MOCK_SENSITIVE' >&2
      exit 37
    fi
    printf '%s\n' '{"server":{"id":222222,"name":"example-new","location":"nl-1","status":"installing","root_pass":"MOCK_SENSITIVE","networks":[{"type":"public","ips":[{"type":"ipv4","ip":"192.0.2.10"}]}]}}'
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
  [[ $result != *MOCK_SENSITIVE* ]] || fail 'выведены чувствительные данные'
  if [[ $status != "$expected" ]]; then
    printf '%s\n' "$result" >&2
    fail "$* вернула $status, ожидалось $expected"
  fi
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

check 0 task -x cloud:template SOURCE_ID=123456
jq -e '.region == "nl-1" and .availability_zone == "ams-1" and
  .configuration.disk_type == "nvme" and .configuration.disk_mb == 15360 and
  .configuration.bandwidth_mbps == 1000 and (has("id")|not)' <<< "$result" >/dev/null
check 0 task -x cloud:regions
[[ $result == *nl-1* && $result == *ru-1* ]] || fail 'регионы не получены из каталогов'
check 0 task -x cloud:presets REGION=ru-1
[[ $result == *ru-1* && $result != *nl-1* ]] || fail 'тарифы не отфильтрованы'
check 0 task -x cloud:configurators REGION=nl-1
[[ $result == *nl-1* ]] || fail 'конфигуратор не найден'

export MOCK_PLAN="$sandbox/server-plan.json"
plan_task=(task -x cloud:plan "PLAN=$MOCK_PLAN")
source_args=(SOURCE_ID=123456 NAME=example-new)
check 2 "${plan_task[@]}" NAME=example-new
check 0 env HOSTNAME=system-host "${plan_task[@]}" SOURCE_ID=123456
jq -e '.target.name == "new-vps" and .target.hostname == null' "$MOCK_PLAN" >/dev/null
unlink "$MOCK_PLAN"
check 2 "${plan_task[@]}" "${source_args[@]}" CPU=0
check 2 "${plan_task[@]}" "${source_args[@]}" PRESET_ID=77 CONFIGURATOR_ID=51
check 2 "${plan_task[@]}" "${source_args[@]}" PRESET_ID=77 DISK=15360
check 2 "${plan_task[@]}" "${source_args[@]}" HOSTNAME=bad..host
check 2 "${plan_task[@]}" "${source_args[@]}" "CLOUD_INIT=$sandbox/missing"
check 1 "${plan_task[@]}" "${source_args[@]}" REGION=de-1
[[ $result == *'Нет подходящей конфигурации'* && $result == *'"id": 91'* ]] || fail 'дорогой тариф выбран автоматически'
check 1 "${plan_task[@]}" "${source_args[@]}" CPU=99
check 1 "${plan_task[@]}" "${source_args[@]}" RAM=1025
check 1 "${plan_task[@]}" "${source_args[@]}" REGION=ru-1 CONFIGURATOR_ID=51
check 1 "${plan_task[@]}" "${source_args[@]}" REGION=unknown-1
[[ ! -e $MOCK_PLAN ]] || fail 'ошибочное планирование сохранило план'
check 0 env MOCK_CATALOG=archived "${plan_task[@]}" "${source_args[@]}"
jq -e '.target.configuration.preset_id == 78' "$MOCK_PLAN" >/dev/null
check 0 "${plan_task[@]}" "${source_args[@]}" REGION=ru-1
jq -e '.target.configuration.preset_id == 90 and .target.region == "ru-1" and
  .target.availability_zone == null' "$MOCK_PLAN" >/dev/null

cat > "$sandbox/server.local.json" <<'JSON'
{"SOURCE_ID":123456,"NAME":"from-config","CPU":3,"RAM":2048,"DISK":20480,"SSH_KEY_ID":42}
JSON
printf '#cloud-config\npackage_update: false\n' > "$sandbox/cloud-init.yaml"
check 0 "${plan_task[@]}" "CONFIG=$sandbox/server.local.json" NAME=example-new CPU=2 HOSTNAME=dev-01 \
  PROJECT_ID=55 "CLOUD_INIT=$sandbox/cloud-init.yaml"
jq -e '.target.name == "example-new" and (.target.configuration |
  .mode == "configurator" and .configurator_id == 51 and .cpu == 2 and .ram_mb == 2048 and
  .disk_mb == 20480 and .bandwidth_mbps == 1000) and (.target.cloud_init.sha256|length == 64)' "$MOCK_PLAN" >/dev/null
[[ $(stat -c %a "$MOCK_PLAN") == 600 ]] || fail 'небезопасные права плана'
[[ -z $(awk '/^server create /' "$MOCK_CALLS") ]] || fail 'планирование вызвало создание'

check 2 setsid --wait task -x cloud:create "PLAN=$MOCK_PLAN"
[[ $result == *'интерактивный терминал'* ]] || fail 'без TTY создание не отклонено'
create_in_pty() {
  printf '%s\n' "$1" | script -qec 'task -x cloud:create PLAN="$MOCK_PLAN"' /dev/null
}
check 2 create_in_pty no
[[ $result == *'Создание VPS отменено'* ]] || fail 'отказ не отменил создание'
[[ -z $(awk '/^server create /' "$MOCK_CALLS") ]] || fail 'запрос отправлен до подтверждения'
printf '#changed\n' >> "$sandbox/cloud-init.yaml"
check 1 create_in_pty 'create example-new'
[[ $result == *'План изменился или устарел'* ]] || fail 'изменённый cloud-init не отклонён'
printf '#cloud-config\npackage_update: false\n' > "$sandbox/cloud-init.yaml"

check 0 create_in_pty 'create example-new'
[[ $result == *'"id": 222222'* && $result == *'192.0.2.10'* ]] || fail 'нет результата создания'
[[ $(awk '/^server create /{print}' "$MOCK_CALLS") == *'--configurator-id 51 --cpu 2 --ram 2048M --disk 20480M --bandwidth 1000 --user-data '* ]] ||
  fail 'неверный набор аргументов индивидуальной конфигурации'
[[ $(awk '/^server create /{print}' "$MOCK_CALLS") == *'--image 145 --region nl-1 --ssh-key 42 --disable-ssh-password-auth --hostname dev-01 --availability-zone ams-1 --project-id 55 '* ]] ||
  fail 'неверные параметры образа, SSH, зоны или проекта'

check 0 "${plan_task[@]}" "${source_args[@]}"
jq -e '.source.configuration.cpu == 1 and .target.region == "nl-1" and
  .target.availability_zone == "ams-1" and (.target.configuration |
  .preset_id == 77 and .ram_mb == 1024 and .cpu == 1 and .disk_mb == 15360) and
  .target.image.id == 145 and .target.ssh.id == 42 and .target.ssh.is_default and
  .target.network.public_ipv4 == "new"' "$MOCK_PLAN" >/dev/null
export MOCK_CATALOG=ambiguous
check 37 create_in_pty 'create example-new'
unset MOCK_CATALOG
[[ $result == *'Создание не подтверждено'* ]] || fail 'неоднозначный ответ принят за успех'
[[ $(awk '/^server create /{n++} END{print n+0}' "$MOCK_CALLS") == 2 ]] || fail 'запрос создания повторён'
[[ $(awk '/^server create /{line=$0} END{print line}' "$MOCK_CALLS") == *'--availability-zone ams-1 --preset-id 77 --config '* ]] ||
  fail 'к тарифу переданы лишние параметры либо нет зоны'
[[ $(tail -n 1 "$MOCK_CALLS") == 'server list '* ]] || fail 'после неоднозначного запроса не прочитан список VPS'

printf '%s\n' 'Локальные проверки Timeweb прошли.'
