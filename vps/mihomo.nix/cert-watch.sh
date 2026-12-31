#!/usr/bin/env bash
set -euo pipefail

cert=$1
stamp=$2

[ -r "$cert" ] || exit 0
current=$(sha256sum "$cert" | awk '{print $1}')

if [ -f "$stamp" ]; then
  [ "$(cat "$stamp")" != "$current" ] || exit 0
  systemctl try-restart mihomo.service
fi
printf '%s\n' "$current" > "$stamp"
