#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
app="$HOME/.local/share/sabclip-mobile/mobile.py"
[[ -f "$app" ]] || { echo 'Instale primeiro o SabClip Mobile original.'; exit 1; }
backup="$app.bak.$(date +%s)"
cp -p "$app" "$backup"
install -m 644 mobile.py "$app"
if systemctl --user restart sabclip-mobile.service; then
  for i in {1..15}; do
    if curl -fsS --max-time 3 http://127.0.0.1:18766/api/v1/clips >/dev/null 2>&1; then echo 'API instalada. Site e Tailscale preservados.'; exit 0; fi
    sleep 1
  done
fi
cp -p "$backup" "$app"
systemctl --user restart sabclip-mobile.service
echo 'A atualização falhou; servidor anterior restaurado.' >&2
exit 1
