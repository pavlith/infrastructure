#!/usr/bin/env bash
set +x
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/timeweb.sh"

id=${1:-}
output=${2:-}
profile=${3:-}
if [[ ! $id =~ ^[1-9][0-9]*$ || ! $output =~ ^inventory/hosts\.[[:alnum:]_-]+\.yml$ ||
      ! $profile =~ ^(base|dev|full)$ || -e $output || -L $output ]] ||
   ! git check-ignore -q -- "$output"; then
  fail 'Укажите SERVER_ID, PROFILE (base, dev, full) и новый локальный файл inventory/hosts.<имя>.yml.' 2
fi

timeweb_setup
timeweb_request raw server get "$id"
inventory=$(jq -ces --arg id "$id" --arg profile "$profile" '
  select(length == 1) | .[0].server | select((.id | tostring) == $id) |
  [.networks[]? | select(.type == "public") | .ips[]? |
    select(.type == "ipv4") | .ip | strings] | unique |
  select(length == 1) | .[0] |
  select(test("^[0-9]{1,3}(\\.[0-9]{1,3}){3}$") and
    (split(".") | all(tonumber <= 255))) |
  {all:{children:{development:{hosts:{("vps_" + $id):{
    ansible_host:., ansible_user:"ubuntu", server_profile:$profile
  }}}}}}
' <<< "$response" 2>/dev/null) || fail 'Timeweb не вернул один публичный IPv4 для указанного SERVER_ID.'

# JSON также является YAML. Сохраняются только поля для Ansible.
umask 077
(set -o noclobber; jq . <<< "$inventory" > "$output")
printf 'Inventory сохранён в %s. Цель: vps_%s\n' "$output" "$id"
