#!/usr/bin/env bash
set -euo pipefail

operation=$1
inventory=${2:-}
target=${3:-}
if [[ -z $inventory || ! -f $inventory ]]; then
  printf '%s\n' 'Укажите INVENTORY с путём к локальному YAML inventory.' >&2
  exit 2
fi
inventory=$(realpath -- "$inventory")
if [[ $inventory != "$PWD"/inventory/*.yml && $inventory != "$PWD"/inventory/*.yaml ]] ||
   ! git check-ignore -q -- "$inventory"; then
  printf '%s\n' 'Для этой операции нужен исключённый из Git inventory в каталоге inventory/.' >&2
  exit 2
fi

export ANSIBLE_CONFIG="$PWD/ansible/ansible.cfg"
if [[ $operation == inventory ]]; then
  exec ansible-inventory -i "$inventory" --graph
fi
if [[ ! $target =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ || $target == all || $target == ungrouped ]]; then
  printf '%s\n' 'Укажите TARGET с именем одного хоста или именованной группы.' >&2
  exit 2
fi
if ! ansible-inventory -i "$inventory" --list |
  jq -e --arg target "$target" 'has($target) or (._meta.hostvars | has($target))' >/dev/null; then
  printf '%s\n' 'TARGET отсутствует в inventory.' >&2
  exit 2
fi

args=(-i "$inventory" -e "target=$target")
case "$operation" in
  ping) exec ansible "$target" -i "$inventory" -m ansible.builtin.ping ;;
  check) args+=(--check) ;;
  full) ;;
  base|dev|docker|caddy|codex|verify|three_x_ui|three_x_ui_status|three_x_ui_verify|three_x_ui_backup) args+=(--tags "$operation") ;;
  *) exit 2 ;;
esac
exec ansible-playbook "${args[@]}" ansible/playbook.yml
