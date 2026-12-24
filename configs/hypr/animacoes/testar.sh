#!/usr/bin/env bash
# Passa para o proximo estilo de animacao (ou aplica o numero dado). Vale ate o
# proximo `hyprctl reload`; `testar.sh 0` volta ao que esta no hyprland.conf.
dir="$(dirname "$(readlink -f "$0")")"; st="${XDG_RUNTIME_DIR:-/tmp}/animacao-atual"
n="${1:-$(( ($(cat "$st" 2>/dev/null || echo 0) % 5) + 1 ))}"
echo "$n" > "$st"
if [ "$n" = 0 ]; then hyprctl reload >/dev/null; hyprctl keyword bind "SUPER, F9, exec, $dir/testar.sh" >/dev/null; notify-send -t 2500 "Animação" "Original"; exit; fi
f=("$dir/$n"-*.conf); hyprctl keyword source "${f[0]}" >/dev/null
notify-send -t 2500 "Animação $n de 5" "$(sed -n '1s/^# //p' "${f[0]}")"
