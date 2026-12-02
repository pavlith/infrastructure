#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  render)
    key_file=${2:-}
    output=${3:?}
    if [[ $key_file != *.pub || ! -f $key_file ]]; then
      printf '%s\n' 'Укажите SSH_PUBLIC_KEY с путём к публичному ключу .pub.' >&2
      exit 2
    fi
    mapfile -t lines < "$key_file"
    read -r kind key _ <<< "${lines[0]:-}"
    if [[ ${#lines[@]} != 1 || ! $kind =~ ^(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com)$ ||
          ! $key =~ ^[A-Za-z0-9+/]+=*$ ]] ||
       ! ssh-keygen -lf "$key_file" >/dev/null 2>&1; then
      printf '%s\n' 'Ожидался один действительный публичный ключ OpenSSH.' >&2
      exit 2
    fi
    umask 077
    mkdir -p -- "$(dirname -- "$output")"
    staged=$(mktemp -- "${output}.XXXXXX")
    trap 'rm -f -- "$staged"' EXIT
    sed "s|__SSH_PUBLIC_KEY__|$kind $key|" cloud-init/ubuntu-26.04.yaml > "$staged"
    mv -T -- "$staged" "$output"
    printf 'Cloud-init сохранён в %s\n' "$output"
    ;;
  check)
    if [[ -n ${2:-} ]]; then
      cloud-init schema --config-file "$2"
    else
      cloud-init schema --config-file cloud-init/ubuntu-26.04.yaml
    fi
    ;;
  *) exit 2 ;;
esac
