#!/usr/bin/env bash
source "$(dirname -- "${BASH_SOURCE[0]}")/timeweb.sh"

operation=${1:-}
domain=${2:-}
server_id=${3:-}
ttl=300
[[ $operation =~ ^(list|plan|apply|verify)$ ]] || fail 'Неизвестная операция DNS.' 2
[[ $domain =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?\.[a-z][a-z0-9-]+$ && ${#domain} -le 127 ]] ||
  fail 'Укажите DOMAIN, например pavlith.online.' 2
command -v dig >/dev/null || fail 'Установите dig.'
timeweb_setup

if [[ $operation == apply ]]; then
  command -v flock >/dev/null || fail 'Установите flock.'
  umask 077
  mkdir -p state
  exec 9>"state/dns-${domain}.lock"
  flock -n 9 || fail "DNS для $domain уже изменяется локально."
fi

dns_api() {
  local result
  if ! result=$(timeweb_request raw "$@" && printf '%s\n' "$response"); then
    fail "Timeweb Cloud API не выполнил запрос DNS ($*). Проверьте доступность зоны и права токена."
  fi
  response=$result
}

read_zone() {
  dns_api domain info "$domain"
  zone=$(jq -ce --arg domain "$domain" '.domain | select(.fqdn == $domain and (.subdomains | type == "array"))' <<< "$response") ||
    fail "Домен $domain отсутствует в ответе Timeweb Cloud API."
}

read_records() {
  dns_api domain record list "$1" --all
  records=$(jq -ce --arg fqdn "$1" '
    .dns_records | select(type == "array") |
    map({id, fqdn: (.fqdn // (if .data.subdomain then (.data.subdomain + "." + $fqdn) else $fqdn end)),
         type, ttl, value: .data.value})' <<< "$response") ||
    fail "Timeweb Cloud API не вернул записи для $1."
}

dns_query() {
  local ns=$1 name=$2 type=$3
  shift 3
  answer=$(dig +time=3 +tries=2 "@$ns" "$name." "$type" +noall +comments +answer "$@") ||
    fail "DNS-запрос $type для $name через $ns завершился ошибкой."
  [[ $answer =~ status:\ (NOERROR|NXDOMAIN), ]] || fail "DNS-сервер $ns вернул ошибку для $name $type."
}

read_zone
read_records "$domain"
root_records=$records
mapfile -t nameservers < <(dig @1.1.1.1 +time=3 +tries=2 +short NS "$domain." | tr '[:upper:]' '[:lower:]' | sort -u)
(("${#nameservers[@]}" > 0)) || fail "Не удалось получить NS для $domain через 1.1.1.1."
printf 'Делегированные NS: %s\n' "${nameservers[*]}"
for ns in "${nameservers[@]}"; do
  [[ $ns =~ ^ns[12]\.timeweb\.ru\.$|^ns[34]\.timeweb\.org\.$ ]] ||
    fail "Зона $domain делегирована на $ns. Для изменений нужен доступ к DNS у текущего провайдера."
done

if [[ $operation != list ]]; then
  [[ $server_id =~ ^[1-9][0-9]*$ && $server_id != 9682621 ]] || fail 'Укажите ID нового VPS.' 2
  timeweb_request raw server get "$server_id"
  ip=$(jq -er --arg id "$server_id" '
    .server | select((.id | tostring) == $id) |
    [.networks[]? | select(.type == "public") | .ips[]? | select(.type == "ipv4") | .ip] |
    unique | select(length == 1) | .[0] |
    select(type == "string" and test("^[0-9]{1,3}(\\.[0-9]{1,3}){3}$") and
           (split(".") | all(tonumber <= 255)) and . != "88.218.169.82")' <<< "$response") ||
    fail 'Timeweb не вернул один публичный IPv4 нового VPS.'
  ipv6=$(jq -c '[.server.networks[]? | select(.type == "public") | .ips[]? | select(.type == "ipv6") | .ip]' <<< "$response")
  printf 'Цель Timeweb: %s, IPv4 %s, IPv6 %s\n' "$server_id" "$ip" "$ipv6"
fi

read_target() {
  registered=$(jq -r --arg name "$name" 'any(.subdomains[]; .fqdn == $name)' <<< "$zone")
  records='[]'
  if [[ $registered == true ]]; then
    read_records "$name"
  fi
  current=$(jq -nc --argjson root "$root_records" --argjson sub "$records" --arg name "$name" '
    $root + $sub | map(select(.fqdn == $name)) | unique_by(.id)')
}

check_authority() {
  local ns type ns_answers api_answers a_answer
  for ns in "${nameservers[@]}"; do
    for type in A AAAA CNAME; do
      case "$type" in
        A) dns_query "$ns" "$name" A +norecurse; a_answer=$answer ;;
        AAAA) dns_query "$ns" "$name" AAAA +norecurse ;;
        CNAME) answer=$a_answer ;;
      esac
      [[ $answer =~ flags:[^\;]*[[:blank:]]aa([[:blank:]]|\;) ]] ||
        fail "$ns не возвращает авторитетный ответ для $name."
      ns_answers=$(awk -v type="$type" '$4 == type {print tolower($5)}' <<< "$answer" | sed 's/\.$//' | sort -u)
      api_answers=$(jq -r --arg type "$type" '.[] | select(.type == $type) | .value | ascii_downcase | sub("\\.$"; "")' <<< "$current" | sort -u)
      [[ $ns_answers == "$api_answers" ]] ||
        fail "$name $type: Timeweb API и $ns расходятся (API: ${api_answers:-пусто}; DNS: ${ns_answers:-пусто}). Повторите после публикации зоны."
    done
  done
}

if [[ $operation == list ]]; then
  printf '%s\n' "$root_records" | jq .
fi

declare -A plans snapshots
blocked=false
for name in "cp.$domain" "v.$domain"; do
  read_target
  if [[ $operation == list ]]; then
    jq --arg name "$name" '{name: $name, records: .}' <<< "$current"
    continue
  fi
  check_authority
  a_records=$(jq -c '[.[] | select(.type == "A")]' <<< "$current")
  count=$(jq length <<< "$a_records")
  if jq -e 'any(.[]; .type == "AAAA" or .type == "CNAME")' <<< "$current" >/dev/null ||
     ((count > 1)); then
    printf '%s: конфликт, требуется отдельно согласовать изменение %s\n' "$name" "$current"
    blocked=true
  elif ((count == 0)); then
    plans[$name]=add
    printf '%s: создать A %s с TTL %s\n' "$name" "$ip" "$ttl"
  elif jq -e --arg ip "$ip" '.[0].value == $ip' <<< "$a_records" >/dev/null; then
    plans[$name]=keep
    printf '%s: A %s, TTL %s\n' "$name" "$ip" "$(jq -r '.[0].ttl' <<< "$a_records")"
  else
    plans[$name]=update
    printf '%s: конфликт %s, предложенная замена A %s\n' "$name" "$a_records" "$ip"
  fi
  snapshots[$name]=$current
done

[[ $blocked == false ]] || fail 'Изменения DNS остановлены до согласования конфликтов.'
case "$operation" in
  list|plan) exit 0 ;;
  verify)
    for name in "cp.$domain" "v.$domain"; do
      [[ ${plans[$name]} == keep ]] || fail "Timeweb API ещё не содержит нужную A-запись для $name."
      for resolver in 1.1.1.1 8.8.8.8; do
        dns_query "$resolver" "$name" A
        [[ $(awk '$4 == "A" {print $5}' <<< "$answer" | sort -u) == "$ip" &&
           $(awk '$4 == "CNAME" {print $5}' <<< "$answer") == '' ]] ||
          fail "$name через $resolver ещё не разрешается в $ip."
        dns_query "$resolver" "$name" AAAA
        [[ $(awk '$4 == "AAAA" {print $5}' <<< "$answer") == '' ]] ||
          fail "$name через $resolver содержит AAAA."
        printf '%s через %s: %s\n' "$name" "$resolver" "$ip"
      done
    done
    exit 0
    ;;
esac

for name in "cp.$domain" "v.$domain"; do
  if [[ ${plans[$name]} == update ]]; then
    [[ -t 0 ]] || fail "Для замены A-записи $name нужен интерактивный терминал." 2
    printf 'Введите «replace %s %s» для подтверждения: ' "$name" "$ip"
    read -r consent
    [[ $consent == "replace $name $ip" ]] || fail 'Замена DNS не подтверждена.'
  fi
done

for name in "cp.$domain" "v.$domain"; do
  [[ ${plans[$name]} != keep ]] || continue
  read_zone
  read_records "$domain"
  root_records=$records
  read_target
  [[ $current == "${snapshots[$name]}" ]] || fail "План для $name устарел. Повторите dns:plan."
  check_authority
  if [[ ${plans[$name]} == add ]]; then
    if [[ $registered == false ]]; then
      dns_api domain subdomain add "$name"
      read_zone
      read_records "$domain"
      root_records=$records
      read_target
      [[ $registered == true ]] || fail "Timeweb не зарегистрировал поддомен $name."
      [[ $current == "${snapshots[$name]}" ]] || fail "Создание поддомена $name добавило записи. Повторите dns:plan."
    fi
    dns_api domain record add "$name" --type A --value "$ip" --ttl "$ttl"
  else
    id=$(jq -er '.[] | select(.type == "A") | .id | numbers' <<< "$current")
    jq -e --argjson id "$id" --arg name "$name" 'any(.[]; .id == $id and .fqdn == $name)' <<< "$records" >/dev/null ||
      fail "$name: A-запись недоступна на уровне поддомена. Для замены используйте панель Timeweb."
    dns_api domain record update "$name" "$id" --type A --value "$ip"
  fi
  read_records "$domain"
  root_records=$records
  read_target
  jq -e --arg ip "$ip" '[.[] | select(.type == "A") | .value] == [$ip]' <<< "$current" >/dev/null ||
    fail "Timeweb не подтвердил новую A-запись для $name."
  printf '%s: A %s, TTL %s\n' "$name" "$ip" "$(jq -r '.[] | select(.type == "A") | .ttl' <<< "$current")"
done
