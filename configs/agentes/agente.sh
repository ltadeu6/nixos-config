# agente: os agentes pessoais fixos do Claude (home/agentes.nix).
#
#   agente            menu: escolhe com quem falar
#   agente pc         abre a conversa do agente neste terminal
#   agente lista      situacao de cada um
#   agente janelas    abre no workspace 1 as janelas que faltam
#
# Cada agente roda num servidor tmux proprio (tmux -L agente-<id>), num servico
# do usuario agente-<id>. Fechar a janela nao encerra nada.
# AGENTES (json) e TMUX_CONF vem do home/agentes.nix.

ESTADO="${AGENTE_ESTADO:-${XDG_STATE_HOME:-$HOME/.local/state}/agentes}"
SESSOES="${AGENTE_SESSOES:-$HOME/.claude/sessions}"
PASTAS="${AGENTE_PASTAS:-$HOME/Agentes}"
PROJETOS="${AGENTE_PROJETOS:-$HOME/.claude/projects}"
GRUPO="https://github.com/ltadeu6/Pessoal.git"

projeto() { printf '%s/%s' "$PROJETOS" "$(printf %s "$1" | sed 's/[^A-Za-z0-9]/-/g')"; }

ids() { jq -r '.[].id' "$AGENTES"; }
campo() { jq -r --arg i "$1" --arg c "$2" '.[] | select(.id == $i) | .[$c] // empty' "$AGENTES"; }
existe() { [ -n "$(campo "$1" nome)" ] || { echo "agente desconhecido: $1 (use: $(ids | paste -sd' '))" >&2; exit 2; }; }
sessao() { cat "$ESTADO/$1" 2>/dev/null || true; }
tm() { local i="$1"; shift; tmux -L "agente-$i" "$@"; }

# Dados da sessao do Claude aberta com este id, em qualquer terminal. Confere o
# inicio do processo, porque o pid pode ter sido reaproveitado.
aberta() {
  local f pid ini
  [ -n "$1" ] || return 1
  for f in "$SESSOES"/*.json; do
    [ -e "$f" ] || continue
    read -r pid ini < <(jq -r --arg s "$1" 'select(.sessionId == $s) | "\(.pid) \(.procStart // "")"' "$f" 2>/dev/null) || continue
    [ -r "/proc/$pid/stat" ] || continue
    [ -z "$ini" ] || [ "$(sed 's/.*) //' "/proc/$pid/stat" | cut -d' ' -f20)" = "$ini" ] || continue
    jq -r '.status // "aberta"' "$f"
    return 0
  done
  return 1
}

# O app do Claude agrupa as conversas pelo repositorio do GitHub da pasta e mostra o
# ramo embaixo do nome. Este repositorio nao existe: so da nome ao grupo. O push e
# barrado por gancho; com remote.origin.pushurl o app nao agrupa (testado). A memoria e a mesma de ~, comum aos quatro.
preparar() {
  local id="$1" d="$PASTAS/$1" p
  p="$(projeto "$d")"
  mkdir -p "$d" "$p" "$(projeto "$HOME")/memory"
  [ -d "$d/.git" ] || git -C "$d" init -q
  git -C "$d" symbolic-ref HEAD "refs/heads/$(campo "$id" ramo)"
  git -C "$d" config remote.origin.url "$GRUPO"
  git -C "$d" config --unset-all remote.origin.pushurl || true
  mkdir -p "$d/.git/hooks"
  printf '#!/bin/sh\necho "repositorio so de agrupamento: nada a enviar" >&2\nexit 1\n' > "$d/.git/hooks/pre-push"
  chmod +x "$d/.git/hooks/pre-push"
  git -C "$d" config status.showUntrackedFiles no
  if [ ! -L "$p/memory" ]; then
    rmdir "$p/memory" 2>/dev/null || true
    [ -e "$p/memory" ] || ln -s "$(projeto "$HOME")/memory" "$p/memory"
  fi
}

rodar() { # laco dentro do tmux: se o Claude sair, a mesma conversa volta
  local id="$1" nome papel sid ini args novo velho
  nome="$(campo "$id" nome)"; papel="$(campo "$id" papel)"
  mkdir -p "$ESTADO"
  preparar "$id"
  novo="$(projeto "$PASTAS/$id")"; velho="$(projeto "$HOME")"
  cd "$PASTAS/$id"
  export AGENTE_ID="$id"
  while true; do
    sid="$(sessao "$id")"
    if aberta "$sid" >/dev/null; then
      clear
      echo "$nome: esta conversa esta aberta em outra janela. Feche a outra e ela continua aqui."
      while aberta "$sid" >/dev/null; do sleep 3; done
    fi
    if [ -n "$sid" ] && [ -e "$novo/$sid.jsonl" ]; then
      args=(--resume "$sid")
      # `touch ~/.local/state/agentes/<id>.copiar`: reabre como copia, entrada nova no app
      if [ -e "$ESTADO/$id.copiar" ]; then
        rm "$ESTADO/$id.copiar"
        args+=(--fork-session)
      fi
    elif [ -n "$sid" ] && [ -e "$velho/$sid.jsonl" ]; then
      # conversa que nasceu em ~: o app guarda o grupo de quando ela nasceu, entao
      # continua numa copia (id novo, gravado pelo gancho). A original fica em ~.
      cp -r "$velho/$sid" "$novo/" 2>/dev/null || true
      cp "$velho/$sid.jsonl" "$novo/$sid.jsonl.tmp" && mv "$novo/$sid.jsonl.tmp" "$novo/$sid.jsonl"
      args=(--resume "$sid" --fork-session)
    else
      sid="$(uuidgen)"
      echo "$sid" > "$ESTADO/$id"
      args=(--session-id "$sid")
    fi
    ini=$SECONDS
    claude "${args[@]}" --name "$nome" --remote-control="$nome" \
      --settings "$(jq -nc --arg c "$AGENTE_BIN _sessao $id" \
        '{hooks: {SessionStart: [{hooks: [{type: "command", command: $c}]}]}}')" \
      --add-dir "$HOME" --append-system-prompt "$papel" || true
    if (( SECONDS - ini < 15 )); then
      echo "$nome: o Claude saiu logo ao abrir. Tentando de novo em 30 s."
      sleep 30
    fi
  done
}

gancho() { # SessionStart: /clear troca o id da conversa, entao guarda o atual
  local id="$1" sid
  sid="$(jq -r '.session_id // empty')"
  if [ -n "$sid" ]; then
    mkdir -p "$ESTADO"
    echo "$sid" > "$ESTADO/$id.novo"
    mv "$ESTADO/$id.novo" "$ESTADO/$id"
  fi
  # o agente pode ter subido antes do Hyprland: le o Wayland atual a cada comando
  if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
    # shellcheck disable=SC2016
    echo 'eval "$(systemctl --user show-environment 2>/dev/null | grep -E "^(WAYLAND_DISPLAY|DISPLAY|HYPRLAND_INSTANCE_SIGNATURE|XDG_CURRENT_DESKTOP|SSH_AUTH_SOCK)=[A-Za-z0-9_./:-]*$" | sed "s/^/export /")"' >> "$CLAUDE_ENV_FILE"
  fi
}

lista() {
  local id st
  for id in $(ids); do
    if st="$(aberta "$(sessao "$id")")"; then
      case "$st" in busy) st="trabalhando" ;; idle) st="parado, pronto" ;; *) st="aberto ($st)" ;; esac
    elif tm "$id" has-session 2>/dev/null; then st="abrindo"
    else st="desligado"; fi
    printf '%-12s %-28s %s\n' "$id" "$(campo "$id" nome)" "$st"
  done
}

abrir() {
  local id="$1" _
  if ! tm "$id" has-session 2>/dev/null; then
    systemctl --user start "agente-$id.service" || true
    for _ in $(seq 1 50); do tm "$id" has-session 2>/dev/null && break; sleep 0.2; done
  fi
  # permite abrir de dentro de outro tmux
  unset TMUX
  exec tmux -L "agente-$id" attach
}

janelas() {
  local id abertas
  abertas="$(hyprctl -i 0 clients -j | grep -oE '"class": "agente-[a-z]+"' || true)"
  for id in $(ids); do
    case "$abertas" in *"\"agente-$id\""*) continue ;; esac
    hyprctl -i 0 dispatch exec "[workspace $(campo "$id" workspace) silent] kitty --class agente-$id $AGENTE_BIN $id" >/dev/null
    sleep 0.6 # abre sempre na mesma ordem, para o layout sair igual
  done
}

case "${1:-}" in
  "")
    mapfile -t todos < <(ids)
    lista | nl -w2 -s'  '
    read -rp "Falar com qual? " n
    if [[ "$n" =~ ^[0-9]+$ ]] && (( n >= 1 && n <= ${#todos[@]} )); then n="${todos[n-1]}"; fi
    [ -n "$n" ] || exit 0
    existe "$n"; abrir "$n" ;;
  lista) lista ;;
  janelas) janelas ;;
  -h|--help|ajuda) echo "agente [$(ids | paste -sd'|')|lista|janelas]  (sem nada: menu)" ;;
  _rodar) existe "$2"; rodar "$2" ;;
  _sessao) existe "$2"; gancho "$2" ;;
  _iniciar) existe "$2"; tmux -L "agente-$2" -f "$TMUX_CONF" new-session -d -s agente -n "$(campo "$2" nome)" -c "$HOME" "$AGENTE_BIN" _rodar "$2" ;;
  *) existe "$1"; abrir "$1" ;;
esac
