# Agentes pessoais fixos do Claude: poucos, com nome fixo, sempre a mesma conversa.
# Os do trabalho (nc-tarefas) sao outra coisa e nao passam por aqui.
# Detalhes no AGENTS.md ("Agentes pessoais").
{ lib, pkgs, ... }:

let
  comum = ''
    Voce e um dos agentes pessoais fixos do usuario; esta conversa volta sozinha depois de reiniciar o PC.
    Os outros sao: Pessoal · PC, Pessoal · Apps, Pessoal · Jogos e música, Pessoal · Assistente.
    Se o pedido for claramente da area de outro, diga qual e em uma linha, mas atenda se o usuario quiser.
    Tarefas do trabalho (CQ, Prati, Nextcloud) sao dos agentes "NC:", abertos pelo servico nc-tarefas.
  '';
  agentes = [
    { id = "pc"; nome = "Pessoal · PC"; area = "NixOS, aparencia do desktop, servidores (NixOracle) e o dongle ESP32."; }
    { id = "apps"; nome = "Pessoal · Apps"; area = "apps Android e sites proprios do usuario."; }
    { id = "jogos"; nome = "Pessoal · Jogos e música"; area = "jogos, mods, saves, teclado/piano e projetos de musica."; }
    { id = "assistente"; nome = "Pessoal · Assistente"; area = "perguntas rapidas, compras, treino e o que nao for dos outros."; }
  ];
  lista = pkgs.writeText "agentes.json" (builtins.toJSON (map (a: {
    inherit (a) id nome;
    workspace = 1;
    papel = "${comum}Sua area: ${a.area}";
  }) agentes));

  agente = pkgs.writeShellApplication {
    name = "agente";
    # claude, kitty e hyprctl vem do perfil do usuario e do sistema
    runtimeInputs = with pkgs; [ coreutils gnugrep gnused jq ncurses systemd tmux util-linux ];
    text = ''
      AGENTES=${lista}
      TMUX_CONF=${../configs/agentes/tmux.conf}
      AGENTE_BIN="$0"
    '' + builtins.readFile ../configs/agentes/agente.sh;
  };
in
{
  home.packages = [ agente ];

  systemd.user.services = lib.listToAttrs (map (a: lib.nameValuePair "agente-${a.id}" {
    Unit = {
      Description = "Agente ${a.nome} (agente ${a.id})";
      # rebuild nao derruba conversa em andamento; vale no proximo boot
      X-SwitchMethod = "keep-old";
    };
    Service = {
      Type = "forking";
      ExecStart = "${agente}/bin/agente _iniciar ${a.id}";
      ExecStop = "${pkgs.tmux}/bin/tmux -L agente-${a.id} kill-server";
      Environment = [
        "PATH=/run/wrappers/bin:%h/.nix-profile/bin:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin"
      ];
      Restart = "always";
      RestartSec = "10s";
    };
    Install.WantedBy = [ "default.target" ];
  }) agentes);
}
