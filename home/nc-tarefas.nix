# Tarefas enviadas pelo Nextcloud: o servico vigia os arquivos do usuario no
# NixOracle por ssh; quando chega algo novo, baixa, faz uma triagem com
# `claude -p` e, se for tarefa, abre um agente Claude interativo (Remote Control
# ligado) num kitty no workspace 5, ou numa janela do `tmux -L nc-tarefas` sem
# Hyprland. O servico `claude-rc` deixa um servidor de Remote Control sempre de pe
# em ~/Tarefas. Detalhes no AGENTS.md ("Tarefas do Nextcloud").
{ pkgs, ... }:

let
  nc-tarefa = pkgs.writeShellApplication {
    name = "nc-tarefa";
    runtimeInputs = [ pkgs.python3 pkgs.openssh pkgs.libnotify pkgs.tmux ];
    text = ''
      export NC_TAREFA_INSTRUCOES=${../configs/nc-tarefas/instrucoes-agente.md}
      # caminho deste comando, para os agentes (nc-tarefa.py, comando_nc)
      export NC_TAREFA_BIN="$0"
      exec python3 ${../configs/nc-tarefas/nc-tarefa.py} "$@"
    '';
  };

  # Servidor de Remote Control: sessoes novas abertas pelo celular/claude.ai nascem
  # em ~/Tarefas. Sem rede por ~10 min o servidor sai sozinho; o laco o reabre.
  claude-rc-servidor = pkgs.writeShellApplication {
    name = "claude-rc-servidor";
    runtimeInputs = [ pkgs.git ];
    text = ''
      mkdir -p "$HOME/Tarefas"
      cd "$HOME/Tarefas"
      # grupo "Trabalho" no app do Claude, tambem para as tarefas em NC/ (ver
      # "Agentes pessoais" no AGENTS.md)
      [ -d .git ] || git init -q
      git symbolic-ref HEAD refs/heads/tarefas
      git config remote.origin.url https://github.com/ltadeu6/Trabalho.git
      # push barrado por gancho: com remote.origin.pushurl o app nao agrupa
      git config --unset-all remote.origin.pushurl || true
      mkdir -p .git/hooks
      printf '#!/bin/sh\necho "repositorio so de agrupamento: nada a enviar" >&2\nexit 1\n' > .git/hooks/pre-push
      chmod +x .git/hooks/pre-push
      git config status.showUntrackedFiles no
      while true; do
        claude remote-control --spawn same-dir || true
        sleep 30
      done
    '';
  };
in
{
  home.packages = [ nc-tarefa ];

  # Sem dependencia da sessao grafica: o vigia roda sempre; abrir o terminal usa
  # `hyprctl -i 0` e, sem Hyprland, uma janela do `tmux -L nc-tarefas` (sessao
  # `nc`, num scope proprio). So se o tmux tambem falhar a tarefa fica "lancar".
  systemd.user.services.nc-tarefas = {
    Unit.Description = "Vigia o Nextcloud e abre um agente Claude para tarefas novas";
    Service = {
      ExecStart = "${nc-tarefa}/bin/nc-tarefa vigiar";
      # claude, kitty e hyprctl vem do perfil do usuario e do sistema
      Environment = [
        "PATH=/etc/profiles/per-user/ltadeu6/bin:/run/current-system/sw/bin"
      ];
      Restart = "always";
      RestartSec = "60s";
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Remote Control sempre ligado, num tmux para dar para responder os prompts
  # ("Enable Remote Control?", "Trust ~/Tarefas?"): tmux -L claude-rc attach.
  systemd.user.services.claude-rc = {
    Unit.Description = "Servidor de Remote Control do Claude em ~/Tarefas (tmux -L claude-rc)";
    Service = {
      Type = "forking";
      ExecStart = "${pkgs.tmux}/bin/tmux -L claude-rc new-session -d -s rc ${claude-rc-servidor}/bin/claude-rc-servidor";
      ExecStop = "${pkgs.tmux}/bin/tmux -L claude-rc kill-server";
      Environment = [
        "PATH=/etc/profiles/per-user/ltadeu6/bin:/run/current-system/sw/bin"
      ];
      Restart = "always";
      RestartSec = "30s";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
