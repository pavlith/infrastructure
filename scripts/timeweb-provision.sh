#!/usr/bin/env bash
set +x
set -euo pipefail
shopt -s inherit_errexit

scripts=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$scripts/timeweb.sh"

provision_json() {
  jq -eS -L "$scripts" "$@" 'include "timeweb-provision"; '"$filter"
}

read_catalog() {
  local kind=$1 filter args response
  case "$kind" in
    source)
      [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || fail 'Укажите положительный числовой SOURCE_ID.' 2
      args=(server get "$2")
      ;;
    presets) args=(server list-presets) ;;
    configurators) args=(server list-configurators) ;;
    ubuntu) args=(server list-os-images) ;;
    keys_catalog) args=(ssh-key list) ;;
    projects) args=(project list) ;;
    *) fail 'Неизвестный каталог Timeweb.' 2 ;;
  esac
  timeweb_request raw "${args[@]}"
  filter="one | $kind"
  printf '%s\n' "$response" | provision_json -s 2>/dev/null ||
    fail "Timeweb вернул неподдерживаемый формат данных ($kind)."
}

parse_request() {
  local config= arg key overrides='{}' base='{}' filter
  for arg in "$@"; do
    key=${arg%%=*}
    case "$key" in
      CONFIG) config=${arg#*=}; [[ -n $config ]] || fail 'Укажите путь к CONFIG.' 2 ;;
      SOURCE_ID|NAME|HOSTNAME|REGION|CPU|RAM|DISK|PRESET_ID|CONFIGURATOR_ID|SSH_KEY_ID|PROJECT_ID|CLOUD_INIT)
        overrides=$(jq -c --arg key "$key" --arg value "${arg#*=}" '. + {($key):$value}' <<< "$overrides")
        ;;
      *) fail 'Неизвестный аргумент планирования.' 2 ;;
    esac
  done
  if [[ -n $config ]]; then
    [[ -f $config && -r $config ]] || fail 'CONFIG должен указывать на читаемый JSON-файл.' 2
    base=$(jq -ecs 'select(length == 1) | .[0] | objects' < "$config" 2>/dev/null) ||
      fail 'CONFIG должен содержать один JSON-объект.' 2
  fi
  filter='.[0] + .[1] | request'
  printf '%s\n' "$base" "$overrides" | provision_json -s || exit 2
}

cloud_init_details() {
  local path=$1 digest first_line
  [[ -f $path && -r $path ]] || fail 'CLOUD_INIT должен указывать на читаемый файл.' 2
  IFS= read -r first_line < "$path" || true
  [[ $first_line == '#cloud-config' ]] || fail 'CLOUD_INIT должен начинаться строкой #cloud-config.' 2
  if grep -Fq '__SSH_PUBLIC_KEY__' -- "$path"; then
    fail 'Сначала подставьте публичный ключ через task cloud-init:render.' 2
  fi
  digest=$(sha256sum < "$path")
  jq -n --arg path "$path" --arg sha256 "${digest%% *}" '{path:$path,sha256:$sha256}'
}

build_plan() {
  local request=$1 id path user_data=null source presets configs images keys projects='[]' result filter
  id=$(jq -r '.SOURCE_ID' <<< "$request")
  path=$(jq -r '.CLOUD_INIT // empty' <<< "$request")
  if [[ -n $path ]]; then
    user_data=$(cloud_init_details "$path")
  fi
  source=$(read_catalog source "$id")
  presets=$(read_catalog presets)
  configs=$(read_catalog configurators)
  images=$(read_catalog ubuntu)
  keys=$(read_catalog keys_catalog)
  if jq -e 'has("PROJECT_ID")' <<< "$request" >/dev/null; then
    projects=$(read_catalog projects)
  fi
  filter='plan'
  result=$(printf '%s\n' "$request" "$source" "$presets" "$configs" "$images" "$keys" "$projects" "$user_data" |
    provision_json -s) || exit 1
  if jq -e 'has("error")' <<< "$result" >/dev/null; then
    printf '%s\n' "$result" >&2
    exit 1
  fi
  printf '%s\n' "$result"
}

show_template() {
  local id=$1 source presets='[]' configs='[]' filter
  source=$(read_catalog source "$id")
  case "$(jq -r '.configuration.mode' <<< "$source")" in
    preset) presets=$(read_catalog presets) ;;
    configurator) configs=$(read_catalog configurators) ;;
  esac
  filter='. as [$source,$presets,$configs] |
    require($source.id == $id; "API вернул другой исходный VPS.") |
    source_offer($source;$presets;$source.configuration.preset_id) as $preset |
    source_offer($source;$configs;$source.configuration.configurator_id) as $config |
    $source | {region,availability_zone,configuration:(original_configuration($source;$preset;$config) |
      .preset_id=$preset.id | .configurator_id=$config.id | with_entries(select(.value != null))),
      image:"ubuntu-26.04",ssh:{key_selection:"default"},network:{public_ipv4:"new"}}'
  printf '%s\n' "$source" "$presets" "$configs" | provision_json -s --argjson id "$id"
}

show_catalog() {
  local kind=$1 region=${2-} filter presets configs
  case "$kind" in
    regions)
      presets=$(read_catalog presets)
      configs=$(read_catalog configurators)
      filter='[.[][] | .region | select(region_code)] | unique | ["REGION"] + . | .[]'
      printf '%s\n' "$presets" "$configs" | provision_json -rs
      ;;
    presets|configurators)
      [[ $region =~ ^[a-z][a-z0-9-]*-[0-9]+$ ]] || fail 'Некорректный REGION.' 2
      if [[ $kind == presets ]]; then
        filter='["ID","REGION","CPU","RAM_MB","DISK_MB","TYPE","MBPS","PRICE"],
          (.[] | select(.region==$region)|[.id,.region,.cpu,.ram_mb,.disk_mb,.disk_type,.bandwidth_mbps,.price]) | @tsv'
      else
        filter='["ID","REGION","DISK_TYPE","CPU_MIN/MAX/STEP","RAM_MB","DISK_MB"],
          (.[] | select(.region==$region)|[.id,.region,.disk_type,
          (.limits.cpu|join("/")),(.limits.ram_mb|join("/")),(.limits.disk_mb|join("/"))]) | @tsv'
      fi
      read_catalog "$kind" | provision_json -r --arg region "$region"
      ;;
  esac
}

save_plan() (
  local path=$1 plan=$2 temp
  umask 077
  mkdir -p -- "$(dirname -- "$path")"
  temp=$(mktemp -- "${path}.XXXXXX")
  trap 'unlink -- "$temp" 2>/dev/null || true' EXIT
  printf '%s\n' "$plan" > "$temp"
  mv -fT -- "$temp" "$path"
)

submit() (
  local workspace=$1
  shift
  local response filter='one | created'
  cd -- "$workspace" || exit 1
  # У twc числовое имя локального файла имеет приоритет над ID ключа.
  # Чистый каталог и минимальная конфигурация исключают скрытые настройки.
  twc_config="$workspace/twcrc"
  unset TWC_PROJECT TWC_AVAILABILITY_ZONE
  timeweb_request raw server create "$@"
  printf '%s\n' "$response" | provision_json -s 2>/dev/null
)

create_from_plan() (
  local path=$1 plan request current filter workspace user_data expected args name confirmation tty result status matches target
  [[ -f $path && -r $path ]] || fail 'Укажите читаемый PLAN, созданный командой cloud:plan.' 2
  plan=$(jq -eSs 'select(length == 1) | .[0] | objects' < "$path" 2>/dev/null) || fail 'Некорректный JSON плана.' 2
  filter='.request | request'
  request=$(printf '%s\n' "$plan" | provision_json) || exit 2
  target=$(jq -r '.NAME' <<< "$request")
  if ! { exec {tty}<>/dev/tty; } 2>/dev/null; then
    fail 'Для создания VPS требуется интерактивный терминал.' 2
  fi
  current=$(build_plan "$request")
  [[ $current == "$plan" ]] || fail 'План изменился или устарел. Повторите cloud:plan.'
  workspace=$(mktemp -d)
  trap 'rm -rf -- "$workspace"' EXIT
  printf '[default]\n' > "$workspace/twcrc"
  user_data=$(jq -r '.target.cloud_init.path // empty' <<< "$plan")
  if [[ -n $user_data ]]; then
    cp -- "$user_data" "$workspace/cloud-init.yaml"
    expected=$(jq -r '.target.cloud_init.sha256' <<< "$plan")
    status=$(sha256sum < "$workspace/cloud-init.yaml")
    [[ ${status%% *} == "$expected" ]] || fail 'CLOUD_INIT изменился. Повторите cloud:plan.'
  fi

  # Формируем argv из разрешённых флагов и проверенных значений.
  mapfile -d '' -t args < <(jq -jr '.target |
    .configuration as $c |
    ["--name="+.name,"--image",(.image.id|tostring),"--region",.region,
     "--ssh-key",(.ssh.id|tostring),"--disable-ssh-password-auth"] +
    (if .hostname then ["--hostname",.hostname] else [] end) +
    (if .availability_zone then ["--availability-zone",.availability_zone] else [] end) +
    (if .project_id then ["--project-id",(.project_id|tostring)] else [] end) +
    (if $c.mode == "preset" then ["--preset-id",($c.preset_id|tostring)]
     else ["--configurator-id",($c.configurator_id|tostring),"--cpu",($c.cpu|tostring),
       "--ram",($c.ram_mb|tostring)+"M","--disk",($c.disk_mb|tostring)+"M"] +
       (if $c.bandwidth_override_mbps then ["--bandwidth",($c.bandwidth_override_mbps|tostring)] else [] end) end) |
    .[] + "\u0000"' <<< "$plan")
  (("${#args[@]}" >= 8)) || fail 'Не удалось сформировать аргументы создания.'
  if [[ -n $user_data ]]; then
    args+=(--user-data "$workspace/cloud-init.yaml")
  fi

  name="create $target"
  printf '%s\n' "$plan" >&"$tty"
  printf 'Для создания платного VPS введите %q: ' "$name" >&"$tty"
  if ! IFS= read -r -u "$tty" confirmation || [[ $confirmation != "$name" ]]; then
    fail 'Создание VPS отменено.' 2
  fi

  status=0
  result=$(submit "$workspace" "${args[@]}") || status=$?
  if ((status == 0)) && jq -e --argjson source "$(jq '.source.id' <<< "$plan")" '.id != $source' <<< "$result" >/dev/null; then
    printf '%s\n' "$result"
  else
    printf '%s\n' 'Создание не подтверждено. Повторный запрос не отправлен. Проверяю текущий список VPS.' >&2
    if matches=$(bash "$scripts/timeweb.sh" list json | jq -r --arg name "$target" '[.[] | select(.name==$name) | .id] | join(", ")'); then
      if [[ -n $matches ]]; then
        printf 'VPS с таким именем в списке: %s. Проверьте их в Timeweb.\n' "$matches" >&2
      else
        printf '%s\n' 'Совпадений пока нет. Проверьте панель Timeweb перед следующей попыткой.' >&2
      fi
    fi
    exit "$((status == 0 ? 1 : status))"
  fi
)

operation=${1:-}
shift || true
timeweb_setup
case "$operation" in
  template) show_template "${1:-}" ;;
  regions|presets|configurators) show_catalog "$operation" "$@" ;;
  plan)
    path=${1:-state/server-plan.json}
    shift
    request=$(parse_request "$@")
    plan=$(build_plan "$request")
    save_plan "$path" "$plan"
    printf 'План сохранён в %s\n' "$path" >&2
    printf '%s\n' "$plan"
    ;;
  create) create_from_plan "${1:-state/server-plan.json}" ;;
  *) fail 'Неизвестная операция планирования.' 2 ;;
esac
