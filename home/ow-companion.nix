# Companion do Outer Wilds: ponte entre o mod (OWML, dentro do Wine) e o
# `claude -p`. Escuta 127.0.0.1:47780 (HTTP do mod) e 127.0.0.1:47777 (console
# do OWML: sem ouvinte nessa porta o jogo pode travar no carregamento).
# O código fica em ~/Projetos/Codigo/ow-companion; editar e reiniciar o serviço
# basta, sem switch. Ver AGENTS.md ("Outer Wilds companion").
{ pkgs, ... }:

{
  systemd.user.services.ow-companion = {
    Unit.Description = "Ponte do companion do Outer Wilds (mod <-> claude -p)";
    Service = {
      ExecStart = "${pkgs.python3}/bin/python3 -u %h/Projetos/Codigo/ow-companion/bridge/bridge.py";
      # claude vem do perfil do usuario
      Environment = [ "PATH=/etc/profiles/per-user/ltadeu6/bin:/run/current-system/sw/bin" ];
      Restart = "always";
      RestartSec = "10s";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
