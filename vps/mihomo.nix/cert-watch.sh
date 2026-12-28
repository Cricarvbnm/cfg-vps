#!/usr/bin/env bash
set -euo pipefail

cert=$1
stamp=$2

[ -r "$cert" ] || exit 0
current=$(sha256sum "$cert" | awk '{print $1}')

if [ -f "$stamp" ] && [ "$(cat "$stamp")" != "$current" ]; then
  printf '%s\n' "$current" > "$stamp"
  systemctl try-restart mihomo.service
elif [ ! -f "$stamp" ]; then
  printf '%s\n' "$current" > "$stamp"
fi
