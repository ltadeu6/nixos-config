# Barra, notificacoes e menu (Noctalia). Substitui a waybar e o dunst.
#
# Para voltar a waybar: em configs/hypr/hyprland.conf troque noctalia.service
# por waybar.service, e em home/ltadeu6.nix ligue services.dunst.enable.
{ config, pkgs, lib, ... }:

let
  repo = "${config.home.homeDirectory}/Projetos/Sistemas/nixos-config/configs/noctalia";
  link = path: config.lib.file.mkOutOfStoreSymlink "${repo}/${path}";

  noctalia = pkgs.unstable.noctalia.overrideAttrs (o: {
    patches = (o.patches or [ ]) ++ [
      ../configs/noctalia/patches/grupo-centralizado.patch
    ];
    # aviso rapido (OSD) mais largo, sem aumentar a letra
    postPatch = (o.postPatch or "") + ''
      substituteInPlace src/shell/osd/osd_overlay.cpp \
        --replace-fail "Style::controlHeight * 6 + Style::spaceMd" "Style::controlHeight * 10 + Style::spaceMd"
    '';
  });

  # Player oficial do Spotify, sem janela, usado pelo plugin spotify-player. O
  # binario fica fora do store porque cada versao vence em 90 dias; atualizar:
  #   curl -fL https://soloist-builds.spotifycdn.com/soloist_release_x86_64.tar.gz \
  #     | tar xz -C ~/.local/share/soloist soloist
  # Sem estes caminhos ele nao acha o PipeWire e pausa toda musica.
  soloist = pkgs.writeShellScriptBin "soloist" ''
    export LD_LIBRARY_PATH=${lib.makeLibraryPath [ pkgs.pipewire pkgs.libpulseaudio ]}
    export PIPEWIRE_CONFIG_DIR=${pkgs.pipewire}/share/pipewire
    exec "$HOME/.local/share/soloist/soloist" "$@"
  '';
in {
  home.packages = [ noctalia soloist ];

  # Links para o repo, e nao copias no store: a config recarrega na hora com
  # `noctalia msg config-reload`, sem rebuild.
  home.file = {
    ".config/noctalia/config.toml".source = link "config.toml";
    ".config/noctalia/plugins-locais".source = link "plugins-locais";
    ".config/noctalia/pixel-7a.png".source = link "pixel-7a.png";
    ".config/noctalia/palettes/atual.json".source =
      config.lib.file.mkOutOfStoreSymlink
      "${config.home.homeDirectory}/.config/current-theme/noctalia.json";
  };

  # Sem Install, como era a waybar: quem inicia e o exec-once do Hyprland.
  systemd.user.services.noctalia = {
    Unit.Description = "Noctalia (barra, notificacoes e menu)";
    Service = {
      ExecStart = "${noctalia}/bin/noctalia";
      # Os plugins chamam kdeconnect-cli, pactl, python3...
      Environment = [
        "PATH=${noctalia}/bin:/run/wrappers/bin:%h/.nix-profile/bin:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin"
      ];
      Restart = "on-failure";
      RestartSec = "2s";
    };
  };
}
