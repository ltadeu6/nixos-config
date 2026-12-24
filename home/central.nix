# Central do celular: servico que o app Central do PC (~/Projetos/Android/AcordarPC)
# usa para som, musica e desligar. Detalhes no AGENTS.md ("Central do celular").
{ pkgs, ... }:

let
  central-pc = pkgs.writeShellApplication {
    name = "central-pc";
    runtimeInputs = [ pkgs.python3 pkgs.pulseaudio pkgs.playerctl ];
    text = ''
      exec python3 ${../configs/central/central.py} "$@"
    '';
  };
in
{
  home.packages = [ central-pc ];

  systemd.user.services.central-pc = {
    Unit.Description = "Central do celular: som, musica e desligar, so pelo Tailscale";
    Service = {
      ExecStart = "${central-pc}/bin/central-pc servir";
      # virsh e systemctl vem do sistema
      Environment = [ "PATH=/run/current-system/sw/bin" ];
      # com ele o virsh carrega a glibc errada
      UnsetEnvironment = "LD_LIBRARY_PATH";
      Restart = "always";
      RestartSec = "10s";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
