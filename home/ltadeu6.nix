{ config, pkgs, lib, ... }:

let
  # FluidSynth para o teclado MIDI (Arturia Minilab3).
  #
  # Duas coisas que este wrapper resolve, ambas medidas:
  #
  # 1. O fluidsynth queimava 100% de um core desde o login. A causa nao era o
  #    driver de audio: sem `-i` ele abre o shell de comandos proprio, e num
  #    servico systemd o stdin e /dev/null, que retorna EOF na hora -- o shell
  #    entao fica em laco lendo EOF para sempre (thread principal em estado R
  #    com wchan=0, girando em userspace). Medido: 102% com stdin em
  #    /dev/null, 2,2% com o FIFO abaixo.
  #
  #    O FIFO existe porque `-i` sozinho nao serve (sem shell e sem modo
  #    servidor o fluidsynth sai imediatamente) e `-is` abre um shell TCP em
  #    *:9800, em todas as interfaces -- o fluidsynth tem `shell.port` mas
  #    nao tem opcao de endereco de escuta, e o firewall deste host esta
  #    desabilitado. Um FIFO com escritor aberto e nenhum dado deixa o shell
  #    bloqueado no read, inerte, sem abrir socket nenhum.
  #
  # 2. O fluidsynth subia no login mesmo sem teclado conectado e ficava
  #    ligado para sempre. Agora ele so e iniciado quando o Minilab3 aparece
  #    no ALSA seq, e e encerrado quando o teclado e desconectado.
  fluidsynthStart = pkgs.writeShellScript "fluidsynth-start" ''
    set -u

    SOUNDFONT=${pkgs.soundfont-fluid}/share/soundfonts/FluidR3_GM2-2.sf2
    FIFO="''${XDG_RUNTIME_DIR:-/tmp}/fluidsynth-stdin.$$"

    ${pkgs.coreutils}/bin/rm -f "$FIFO"
    ${pkgs.coreutils}/bin/mkfifo -m 600 "$FIFO"
    # Abre o FIFO para leitura E escrita: mantem um escritor vivo, entao o
    # shell do fluidsynth nunca ve EOF e nunca entra no laco.
    exec 9<>"$FIFO"

    FLUID_PID=""

    cleanup() {
      [ -n "$FLUID_PID" ] && kill "$FLUID_PID" 2>/dev/null || true
      ${pkgs.coreutils}/bin/rm -f "$FIFO"
    }
    # INT/TERM precisam SAIR, nao so limpar: com `trap cleanup INT TERM` o
    # handler rodava e o script voltava para o laco, o systemd esperava os 90s
    # de timeout e matava com SIGKILL -- travando todo rebuild e logout.
    trap 'cleanup; exit 0' INT TERM
    trap cleanup EXIT

    # Numero do cliente ALSA seq cujo nome casa com o padrao, ou vazio.
    seq_client() {
      ${pkgs.gawk}/bin/awk -v pat="$1" 'index($0, pat) { print $2; exit }' \
        /proc/asound/seq/clients 2>/dev/null
    }

    fluid_alive() {
      [ -n "$FLUID_PID" ] && kill -0 "$FLUID_PID" 2>/dev/null
    }

    while :; do
      MINI="$(seq_client '"Minilab3"')"

      if [ -n "$MINI" ]; then
        if ! fluid_alive; then
          echo "Minilab3 presente ($MINI): iniciando fluidsynth" >&2
          ${pkgs.fluidsynth}/bin/fluidsynth \
            -a pulseaudio -m alsa_seq -g 1.0 -q "$SOUNDFONT" \
            <&9 >/dev/null 2>&1 &
          FLUID_PID=$!
        fi

        FLUID="$(seq_client 'FLUID Synth')"
        if [ -n "$FLUID" ] \
          && ! ${pkgs.alsa-utils}/bin/aconnect -l 2>/dev/null \
            | grep -q "Connected From:.*$MINI"; then
          echo "Conectando Minilab3 ($MINI) -> FluidSynth ($FLUID)" >&2
          ${pkgs.alsa-utils}/bin/aconnect "$MINI:0" "$FLUID:0" >&2 || true
        fi
      elif fluid_alive; then
        echo "Minilab3 desconectado: encerrando fluidsynth" >&2
        kill "$FLUID_PID" 2>/dev/null || true
        FLUID_PID=""
      fi

      ${pkgs.coreutils}/bin/sleep 2
    done
  '';

  gameSaveBackupRoot = "${config.home.homeDirectory}/Backups/game-saves";
  gameSaveLudusaviPath = "${gameSaveBackupRoot}/ludusavi";
  gameSaveLutrisWinePrefix = "${config.home.homeDirectory}/Games/none";
  gameSaveLutrisUserPath = "${gameSaveLutrisWinePrefix}/drive_c/users/steamuser";
  gameSaveLutrisBackupPath = "${gameSaveBackupRoot}/lutris-wine-userdata";
  gameSaveLudusaviBackup = pkgs.writeShellScript "game-save-ludusavi-backup" ''
    set -eu

    ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg gameSaveLudusaviPath}

    ${pkgs.ludusavi}/bin/ludusavi \
      --try-manifest-update \
      backup \
      --path ${lib.escapeShellArg gameSaveLudusaviPath} \
      --format simple \
      --full-limit 14 \
      --differential-limit 14 \
      --force

    if [ ! -d ${lib.escapeShellArg gameSaveLutrisUserPath} ]; then
      echo "Skipping Lutris Wine user-data snapshot: missing ${gameSaveLutrisUserPath}" >&2
      exit 0
    fi

    snapshot_root=${lib.escapeShellArg "${gameSaveLutrisBackupPath}/snapshots"}
    snapshot="$snapshot_root/backup-$(${pkgs.coreutils}/bin/date -u +%Y%m%dT%H%M%SZ)"
    latest_link=${lib.escapeShellArg "${gameSaveLutrisBackupPath}/latest"}
    link_dest_args=()

    ${pkgs.coreutils}/bin/mkdir -p "$snapshot_root"

    if [ -L "$latest_link" ]; then
      latest_target="$(${pkgs.coreutils}/bin/readlink -f "$latest_link" || true)"
      if [ -n "$latest_target" ] && [ -d "$latest_target" ]; then
        link_dest_args=(--link-dest "$latest_target")
      fi
    fi

    ${pkgs.rsync}/bin/rsync -a --delete \
      "''${link_dest_args[@]}" \
      ${lib.escapeShellArg "${gameSaveLutrisUserPath}/"} \
      "$snapshot/"
    ${pkgs.coreutils}/bin/ln -sfn "$snapshot" "$latest_link"

    ${pkgs.findutils}/bin/find "$snapshot_root" -mindepth 1 -maxdepth 1 -type d \
      -printf '%T@ %p\n' \
      | ${pkgs.coreutils}/bin/sort -rn \
      | ${pkgs.coreutils}/bin/tail -n +15 \
      | ${pkgs.gnused}/bin/sed 's/^[^ ]* //' \
      | ${pkgs.findutils}/bin/xargs -r ${pkgs.coreutils}/bin/rm -rf
  '';
  opencodeWithLibstdcxx = pkgs.symlinkJoin {
    name = "opencode";
    paths = [ pkgs.unstable.opencode ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/opencode \
        --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ pkgs.stdenv.cc.cc.lib ]}
    '';
  };
  # --- TF2 crash watcher -------------------------------------------------
  # O TF2 segfaulta em silencio na troca de mapa (client.so -> vgui2.so).
  # Este servico observa novos coredumps do tf_linux64, guarda o backtrace
  # junto com um snapshot do console.log e avisa na tela.
  tf2Root = "/mnt/games/SteamLibrary/steamapps/common/Team Fortress 2";
  tf2ConsoleLog = "${tf2Root}/tf/console.log";
  tf2CrashReportDir = "${config.home.homeDirectory}/Backups/tf2-crashes";
  tf2CrashStateDir = "${config.xdg.stateHome}/tf2-crashwatch";
  tf2CrashWatch = pkgs.writeShellScript "tf2-crashwatch" ''
    set -eu

    reports=${lib.escapeShellArg tf2CrashReportDir}
    state_dir=${lib.escapeShellArg tf2CrashStateDir}
    cursor="$state_dir/last-coredump-time"
    console_log=${lib.escapeShellArg tf2ConsoleLog}

    ${pkgs.coreutils}/bin/mkdir -p "$reports" "$state_dir"

    # Lista os coredumps do tf_linux64 como "<time_us> <pid>", mais antigos primeiro.
    list_dumps() {
      ${pkgs.systemd}/bin/coredumpctl list --no-legend --json=short tf_linux64 2>/dev/null \
        | ${pkgs.jq}/bin/jq -r '.[] | "\(.time) \(.pid)"' \
        || true
    }

    # Primeira execucao: marca os crashes ja existentes como vistos, para nao
    # despejar o historico inteiro de uma vez.
    if [ ! -f "$cursor" ]; then
      list_dumps | ${pkgs.coreutils}/bin/tail -1 | ${pkgs.gawk}/bin/awk '{print ($1 == "" ? 0 : $1)}' > "$cursor"
      [ -s "$cursor" ] || echo 0 > "$cursor"
    fi

    while :; do
      last="$(${pkgs.coreutils}/bin/cat "$cursor" 2>/dev/null || echo 0)"

      while read -r t pid; do
        [ -n "''${t:-}" ] || continue
        [ "$t" -gt "$last" ] 2>/dev/null || continue

        stamp="$(${pkgs.coreutils}/bin/date -d "@$((t / 1000000))" +%Y%m%d-%H%M%S)"
        out="$reports/crash-$stamp-pid$pid.txt"

        {
          echo "TF2 crash - $(${pkgs.coreutils}/bin/date -d "@$((t / 1000000))" '+%F %T') (pid $pid)"
          echo
          echo "=== coredumpctl info ==="
          ${pkgs.systemd}/bin/coredumpctl info "$pid" 2>&1 \
            | ${pkgs.gnused}/bin/sed -n '/Stack trace of thread/,/^$/p' \
            | ${pkgs.coreutils}/bin/head -30
          echo
          echo "=== console.log (ultimas 200 linhas) ==="
          if [ -f "$console_log" ]; then
            ${pkgs.coreutils}/bin/tail -200 "$console_log" | ${pkgs.coreutils}/bin/tr -d '\r'
          else
            echo "(console.log ausente - con_logfile nao esta ativo em cfg/overrides/autoexec.cfg)"
          fi
        } > "$out" 2>&1

        # console.log e reaproveitado entre partidas; guarda uma copia intacta.
        if [ -f "$console_log" ]; then
          ${pkgs.coreutils}/bin/cp -f "$console_log" "$reports/console-$stamp-pid$pid.log" || true
        fi

        echo "$t" > "$cursor"
        echo "TF2 crashou (pid $pid); relatorio em $out" >&2

        ${pkgs.libnotify}/bin/notify-send \
          --urgency=critical \
          --icon=dialog-error \
          "TF2 crashou" \
          "Relatorio salvo em $out" || true
      done <<EOF
    $(list_dumps)
    EOF

      ${pkgs.coreutils}/bin/sleep 30
    done
  '';

in

{
  imports = [ ./themes.nix ./noctalia.nix ./tf2-cfg.nix ./nc-tarefas.nix ./agentes.nix ./central.nix ./ow-companion.nix ];

  home.username = "ltadeu6";
  home.homeDirectory = "/home/ltadeu6";
  home.stateVersion = "25.11";

  programs.kitty = {
    enable = true;
    settings = {
      font_family = "FiraCode Nerd Font Mono";
      bold_font = "auto";
      italic_font = "auto";
      bold_italic_font = "auto";
      font_size = 16.0;
      disable_ligatures = "cursor";
      copy_on_select = "yes";
      strip_trailing_spaces = "smart";
      enable_audio_bell = "no";
      remember_window_size = "no";
      initial_window_width = 900;
      initial_window_height = 500;
      window_padding_width = 15.0;
      confirm_os_window_close = 0;
      background_opacity = 1;
      dynamic_background_opacity = "yes";
      shell = "fish";
      editor = "nvim";
      close_on_child_death = "yes";
      term = "xterm-kitty";
      # Controle remoto: permite que processos rodando como ltadeu6 enviem
      # comandos e leiam o conteudo de qualquer janela do kitty (inclusive
      # `send-text`, que digita na janela). `socket-only` recusa o canal de
      # escape pelo proprio tty, deixando so o socket abaixo; o socket fica
      # em /run/user/1000, com permissao do usuario.
      #
      # ATENCAO: se houver um shell root aberto num kitty, isto da a qualquer
      # processo do usuario a capacidade de digitar nele -- na pratica, root
      # sem senha para a sessao inteira. Ligado por pedido explicito.
      allow_remote_control = "socket-only";
      # Um socket por instancia (o {kitty_pid}) para instancias nao brigarem
      # pelo mesmo caminho.
      listen_on = "unix:/run/user/1000/kitty-{kitty_pid}.sock";
    };
    # As cores vem do tema atual. `include` de caminho absoluto e resolvido
    # pelo kitty em cada (re)carga, entao SIGUSR1 aplica a troca sem reiniciar.
    extraConfig = ''
      include ${config.home.homeDirectory}/.config/current-theme/kitty-colors.conf
    '';
  };

  # Desligado: quem mostra as notificacoes e o Noctalia (home/noctalia.nix).
  services.dunst = {
    enable = false;
    settings = {
      global = {
        monitor = 0;
        follow = "none";
        width = "(400, 700)";
        height = 300;
        origin = "bottom-right";
        offset = "20x20";
        scale = 0;
        notification_limit = 20;
        progress_bar = false;
        icon_corner_radius = 12;
        icon_corners = "all";
        indicate_hidden = true;
        transparency = 20;
        separator_height = 2;
        padding = 15;
        horizontal_padding = 15;
        text_icon_padding = 15;
        frame_width = 3;
        # frame_color / background / foreground vem do tema, via o drop-in
        # ~/.config/dunst/dunstrc.d/50-theme.conf (ver home/themes.nix).
        gap_size = 0;
        separator_color = "frame";
        sort = true;
        font = "GohuFont 14 Nerd Font Mono";
        line_height = 0;
        markup = "full";
        format = "<b>%s</b>\n%b";
        alignment = "left";
        vertical_alignment = "center";
        show_age_threshold = 60;
        ellipsize = "middle";
        ignore_newline = false;
        stack_duplicates = true;
        hide_duplicate_count = false;
        show_indicators = true;
        enable_recursive_icon_lookup = true;
        icon_theme = "Papirus";
        icon_position = "left";
        min_icon_size = 48;
        max_icon_size = 64;
      };
    };
  };

  gtk = {
    enable = true;
    theme = {
      name = "Adwaita-dark";
      package = pkgs.gnome-themes-extra;
    };
    iconTheme = {
      name = "Adwaita";
      package = pkgs.adwaita-icon-theme;
    };
    font = {
      name = "Sans";
      size = 10;
    };
    gtk3.extraConfig = {
      gtk-application-prefer-dark-theme = 1;
      gtk-toolbar-style = "GTK_TOOLBAR_ICONS";
      gtk-toolbar-icon-size = "GTK_ICON_SIZE_LARGE_TOOLBAR";
      gtk-button-images = 0;
      gtk-menu-images = 0;
      gtk-enable-event-sounds = 1;
      gtk-enable-input-feedback-sounds = 0;
      gtk-xft-antialias = 1;
      gtk-xft-hinting = 1;
      gtk-xft-hintstyle = "hintmedium";
      gtk-xft-rgba = "rgb";
    };
    gtk4.theme = config.gtk.theme;
  };

  home.pointerCursor = {
    gtk.enable = true;
    x11.enable = true;
    name = "Breeze";
    package = pkgs.kdePackages.breeze;
    size = 30;
  };

  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      # sem isto o VS Code fica com as pastas (ex.: arquivos do Pixel)
      "inode/directory" = [ "dev.noctalia.luciole.desktop" ];
      "x-scheme-handler/discord-402572971681644545" = [ "discord-402572971681644545.desktop" ];
      "application/pdf" = [ "org.gnome.Evince.desktop" ];
      "x-scheme-handler/http" = [ "zen.desktop" ];
      "x-scheme-handler/https" = [ "zen.desktop" ];
      "x-scheme-handler/chrome" = [ "zen.desktop" ];
      "text/html" = [ "zen.desktop" ];
      "application/x-extension-htm" = [ "zen.desktop" ];
      "application/x-extension-html" = [ "zen.desktop" ];
      "application/x-extension-shtml" = [ "zen.desktop" ];
      "application/xhtml+xml" = [ "zen.desktop" ];
      "application/x-extension-xhtml" = [ "zen.desktop" ];
      "application/x-extension-xht" = [ "zen.desktop" ];
      "image/png" = [ "org.gnome.eog.desktop" ];
      "image/svg+xml" = [ "org.inkscape.Inkscape.desktop" ];
      "image/jpeg" = [ "org.gnome.eog.desktop" ];
      "video/x-matroska" = [ "mpv.desktop" ];
    };
    associations.added = {
      "application/pdf" = [ "org.gnome.Evince.desktop" ];
      "x-scheme-handler/http" = [ "zen.desktop" ];
      "x-scheme-handler/https" = [ "zen.desktop" ];
      "x-scheme-handler/chrome" = [ "zen.desktop" ];
      "text/html" = [ "zen.desktop" ];
      "application/x-extension-htm" = [ "zen.desktop" ];
      "application/x-extension-html" = [ "zen.desktop" ];
      "application/x-extension-shtml" = [ "zen.desktop" ];
      "application/xhtml+xml" = [ "zen.desktop" ];
      "application/x-extension-xhtml" = [ "zen.desktop" ];
      "application/x-extension-xht" = [ "zen.desktop" ];
      "image/png" = [ "org.gnome.eog.desktop" ];
      "application/x-partial-download" = [ "mpv.desktop" ];
      "image/svg+xml" = [ "org.inkscape.Inkscape.desktop" ];
      "text/plain" = [ "emacs.desktop" ];
      "image/jpeg" = [ "org.gnome.eog.desktop" ];
      "video/x-matroska" = [ "mpv.desktop" ];
    };
  };

  xdg.userDirs = {
    enable = true;
    createDirectories = true;
    setSessionVariables = true;
    desktop = "$HOME/Área de trabalho";
    download = "$HOME/Downloads";
    templates = "$HOME/Modelos";
    publicShare = "$HOME/Público";
    documents = "$HOME/Documentos";
    music = "$HOME/Músicas";
    pictures = "$HOME/Imagens";
    videos = "$HOME/Vídeos";
    projects = "$HOME/Projetos";
  };

  home.sessionVariables = {
    MANPAGER = "most";
    HYPRCURSOR_THEME = "Breeze";
    HYPRCURSOR_SIZE = "30";
    QT_QPA_PLATFORMTHEME = "qt6ct";
  };

  home.packages = with pkgs; [
    tor-browser
    texlive.combined.scheme-full
    foliate
    aria2
    varia
    waybar
    hyprpaper
    sshfs
    zenity # seletor de arquivos do plugin phone-connect (Noctalia)
    pass
    papirus-icon-theme
    trash-cli
    libreoffice
    eza
    wofi
    killall
    python3
    python3Packages.requests
    cmake
    gnumake
    ripgrep
    fd
    ffmpeg
    nixfmt
    editorconfig-core-c
    man
    hyprpicker
    networkmanager
    ludusavi
    prismlauncher
    gimp
    inkscape
    blender
    discord-ptb
    # unstable: o vscode 1.144 do 26.05 nao builda (o patchPhase tenta apagar
    # o rg embutido, que mudou de lugar). Voltar para `vscode` quando corrigir.
    unstable.vscode
    direnv
    unzip
    unstable.codex
    opencodeWithLibstdcxx
    # Release mais nova que o nixpkgs-unstable (atualizar: baixar manifest.zst.json de downloads.claude.ai/claude-code-releases/<versão>/)
    (unstable.claude-code.override { manifest = lib.importJSON ../pkgs/claude-code-manifest.json; })
    zip
    file-roller
    clang-tools
    libxml2
    gdtoolkit_4
    bat
    alpaca
    ispell
    # 2.12.1 quebra ao abrir com PyGObject novo: Gtk.Label(label=<int>) -> TypeError.
    (cartridges.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + ''
        substituteInPlace cartridges/window.py \
          --replace-fail "label=games_no," "label=str(games_no),"
      '';
    }))
    libvterm
    libgccjit
    pavucontrol
    playerctl
    (mpv.override { scripts = [ mpvScripts.mpris ]; }) # MPRIS: aparece na barra
    tenacity
    gnome-connections
    jsbeautifier
    tmux
    stylelint
    html-tidy
    shfmt
    shellcheck
    black
    isort
    pipenv
    jq
    grim
    slurp
    wl-clipboard
    nodejs
    texlab
    gnome-boxes
    android-studio
    sageWithDoc
    evince
    poppler-utils
    fluidsynth
    soundfont-fluid
    alsa-utils
    spotify-player
    unstable.yt-dlp # o do 26.05 nao resolve mais o player do YouTube
    ddcutil # brilho do monitor externo
  ];

  home.file = {
    # vkBasalt so age em jogos iniciados com ENABLE_VKBASALT=1. CAS (Contrast
    # Adaptive Sharpening) realca detalhe de textura sem o halo dos sharpeners
    # comuns -- o maior ganho de nitidez disponivel num engine de 2007 esticado
    # em 3440x1440. toggleKey permite comparar ligado/desligado em jogo.
    ".config/vkBasalt/vkBasalt.conf".text = ''
      effects = cas
      cas:sharpness = 0.40
      toggleKey = Home
      enableOnLaunch = True
      depthCapture = off
    '';
    ".config/hypr/hyprland.conf".source = ../configs/hypr/hyprland.conf;
    # O hyprpaper.conf agora e gerado por tema (home/themes.nix) e o
    # hyprpaper e iniciado com --config apontando para o tema atual, porque
    # o caminho do wallpaper muda de extensao entre temas.
    ".config/hypr/nixos.png".source = ../configs/hypr/nixos.png;
    ".config/hypr/scripts/screenshot-active-window.sh" = {
      executable = true;
      text = ''
        #!/usr/bin/env sh
        set -eu

        GEOMETRY="$(
          hyprctl activewindow -j \
            | jq -r '"\(.at[0]),\(.at[1]) \(.size[0])x\(.size[1])"'
        )"

        grim -g "$GEOMETRY" - | wl-copy --type image/png
      '';
    };

    ".config/hyfetch.json".text = builtins.toJSON {
      preset = "voidgirl";
      mode = "rgb";
      light_dark = "dark";
      lightness = 0.65;
      color_align = {
        mode = "custom";
        custom_colors = {
          "1" = 2;
          "2" = 0;
        };
        fore_back = [ ];
      };
      backend = "neofetch";
      args = null;
      distro = null;
      pride_month_shown = [ ];
      pride_month_disable = false;
    };

    ".config/waybar/config".source = ../configs/waybar/config;
    ".config/waybar/style.css".source = ../configs/waybar/style.css;

    ".config/waybar/air_control.py" = {
      source = ../configs/waybar/air_control.py;
      executable = true;
    };
    ".config/waybar/kdeconnect.sh" = {
      source = ../configs/waybar/kdeconnect.sh;
      executable = true;
    };
    ".config/waybar/sysinfo.sh" = {
      source = ../configs/waybar/sysinfo.sh;
      executable = true;
    };
    ".config/waybar/spotify_status.sh" = {
      source = ../configs/waybar/spotify_status.sh;
      executable = true;
    };
    ".config/waybar/launch.sh" = {
      source = ../configs/waybar/launch.sh;
      executable = true;
    };
    ".config/waybar/switch_sink.sh" = {
      source = ../configs/waybar/switch_sink.sh;
      executable = true;
    };

    ".config/doom/config.el".source = ../configs/doom/config.el;
    ".config/doom/init.el".source = ../configs/doom/init.el;
    ".config/doom/packages.el".source = ../configs/doom/packages.el;

    ".config/wofi/config".source = ../configs/wofi/config;
    # O CSS real do wofi vive em configs/wofi/style.css.in e e gerado por
    # tema; aqui fica so o ponteiro para o tema atual. menu.css importa este
    # arquivo e herda as cores de graca.
    #
    # Caminho ABSOLUTO de proposito. O wofi carrega o CSS com
    # gtk_css_provider_load_from_data, entao um @import relativo e resolvido
    # contra o diretorio de trabalho do processo, nao contra o arquivo -- com
    # "../current-theme/..." o wofi procurava em $PWD/.. e falhava em
    # silencio (so um Gtk-WARNING no stderr, que ninguem ve). A waybar usa
    # load_from_path e resolve relativo ao arquivo, por isso la o caminho
    # relativo funciona: mesma sintaxe, comportamentos diferentes.
    ".config/wofi/style.css".text = ''
      @import "${config.home.homeDirectory}/.config/current-theme/wofi-style.css";
    '';
    ".config/wofi/menu".source = ../configs/wofi/menu;
    ".config/wofi/menu.css".source = ../configs/wofi/menu.css;
  };

  systemd.user.services.fluidsynth = {
    Unit = {
      Description = "FluidSynth software MIDI synthesizer";
      After = [ "pipewire-pulse.service" ];
    };
    Service = {
      Type = "simple";
      ExecStart = "${fluidsynthStart}";
      Restart = "on-failure";
      RestartSec = "5s";
    };
    Install.WantedBy = [ "default.target" ];
  };

  systemd.user.services.game-save-ludusavi-backup = {
    Unit.Description = "Back up game saves with Ludusavi";
    Service = {
      Type = "oneshot";
      ExecStart = "${gameSaveLudusaviBackup}";
    };
  };

  # Waybar como servico para voltar sozinha se cair (ex.: o modulo cava aborta
  # quando o PipeWire e reiniciado). Sem Install: quem inicia e o exec-once do
  # Hyprland, porque o graphical-session.target nao e ativado nesta sessao.
  systemd.user.services.waybar = {
    Unit.Description = "Waybar status bar";
    Service = {
      ExecStart = "${pkgs.waybar}/bin/waybar";
      ExecReload = "${pkgs.coreutils}/bin/kill -SIGUSR2 $MAINPID";
      Restart = "on-failure";
      RestartSec = "2s";
    };
  };

  systemd.user.services.tf2-crashwatch = {
    Unit.Description = "Watch for Team Fortress 2 crashes and capture diagnostics";
    Service = {
      Type = "simple";
      ExecStart = "${tf2CrashWatch}";
      Restart = "always";
      RestartSec = "30s";
    };
    Install.WantedBy = [ "default.target" ];
  };

  systemd.user.timers.game-save-ludusavi-backup = {
    Unit.Description = "Run Ludusavi game-save backup";
    Timer = {
      OnCalendar = "hourly";
      Persistent = true;
      RandomizedDelaySec = "10min";
    };
    Install.WantedBy = [ "timers.target" ];
  };

  home.activation.ociCredentials = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    set -euo pipefail
    key_file="/run/agenix/oci_key"
    config_file="/run/agenix/oci_config"
    if [ -r "$key_file" ] && [ -r "$config_file" ]; then
      mkdir -p "$HOME/.oci"
      chmod 700 "$HOME/.oci"
      ln -sf "$key_file" "$HOME/.oci/key.pem"
      ln -sf "$config_file" "$HOME/.oci/config"
    fi
  '';

  home.activation.openclawGatewayEnv = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    set -euo pipefail
    token_file="/run/agenix/openclaw_gateway_token"
    env_file="$HOME/.config/openclaw/gateway.env"
    if [ -r "$token_file" ]; then
      mkdir -p "$(dirname "$env_file")"
      umask 177
      printf 'OPENCLAW_GATEWAY_TOKEN=%s\n' "$(cat "$token_file")" > "$env_file"
    fi
  '';

  home.activation.importZenFlatpakProfile =
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      set -euo pipefail
      src_dir="$HOME/.var/app/app.zen_browser.zen/.zen"
      dst_dir="$HOME/.zen"
      tmp_dir="$HOME/.zen.hm-import"
      preferred_profile="ajei92g8.Default (release)"

      if [ -e "$dst_dir/profiles.ini" ] || [ ! -d "$src_dir" ]; then
        :
      else
        rm -rf "$tmp_dir"
        cp -a "$src_dir" "$tmp_dir"
        find "$tmp_dir" \( -name lock -o -name .parentlock \) -delete
        mv "$tmp_dir" "$dst_dir"
      fi

      if [ -d "$dst_dir/$preferred_profile" ]; then
        ${pkgs.python3}/bin/python3 - "$dst_dir" "$preferred_profile" <<'PY'
import configparser
import sys
from pathlib import Path

base = Path(sys.argv[1])
preferred = sys.argv[2]

profiles_ini = base / "profiles.ini"
if profiles_ini.exists():
    parser = configparser.RawConfigParser()
    parser.optionxform = str
    parser.read(profiles_ini)
    for section in parser.sections():
        if not section.startswith("Profile"):
            continue
        if parser.has_option(section, "Path"):
            path = parser.get(section, "Path")
            if path == preferred:
                parser.set(section, "Default", "1")
            elif parser.has_option(section, "Default"):
                parser.remove_option(section, "Default")
    with profiles_ini.open("w") as f:
        parser.write(f, space_around_delimiters=False)

    install_id = None
    for section in parser.sections():
        if section.startswith("Install"):
            install_id = section.removeprefix("Install")
            break

    installs_ini = base / "installs.ini"
    installs = configparser.RawConfigParser()
    installs.optionxform = str
    if installs_ini.exists():
        installs.read(installs_ini)
    if install_id is None:
        install_id = "2953CB39A2589173"
    if not installs.has_section(install_id):
        installs.add_section(install_id)
    installs.set(install_id, "Default", preferred)
    installs.set(install_id, "Locked", "1")
    with installs_ini.open("w") as f:
        installs.write(f, space_around_delimiters=False)
PY
      fi
    '';

  services.spotifyd = {
    enable = true;
    settings.global = {
      backend = "pulseaudio";
      device_name = "Nixos Desktop";
      use_mpris = true;
    };
  };

  # Gerenciador de arquivos no terminal (Super+N). O tema vem de
  # ~/.config/yazi/theme.toml, publicado por home/themes.nix.
  # Sem integracao de shell do modulo: ela exige o programs.fish do Home
  # Manager, que geraria um config.fish por cima do atual. O `y` abaixo faz o
  # mesmo -- abre o yazi e, ao sair, entra no diretorio onde ele estava.
  programs.yazi = {
    enable = true;
    enableFishIntegration = false;
    enableBashIntegration = false;
    enableZshIntegration = false;
    settings.mgr = {
      show_hidden = false;
      sort_dir_first = true;
    };
  };

  home.file.".config/fish/functions/y.fish".text = ''
    function y --description 'yazi; ao sair, entra no diretorio aberto'
        set -l tmp (mktemp -t yazi-cwd.XXXXXX)
        command yazi $argv --cwd-file=$tmp
        if read -z cwd <$tmp; and test -n "$cwd"; and test "$cwd" != "$PWD"
            builtin cd -- $cwd
        end
        command rm -f -- $tmp
    end
  '';

  programs.mangohud = {
    enable = true;
    enableSessionWide = true;
  };

  programs.home-manager.enable = true;

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    # home-manager 26.05 deprecated `matchBlocks` (camelCase opts) in favour of
    # `settings`, which uses upstream ssh_config directive names. Attribute keys
    # become `Host <name>` blocks, preserving the `ssh termux` / `ssh win11` aliases.
    settings = {
      termux = {
        HostName = "pixel-7a";
        User = "u0_a254";
        Port = 8022;
      };
      win11 = {
        HostName = "win11";
        User = "user";
        RemoteCommand = "powershell -NoLogo";
        RequestTTY = "yes";
      };
    };
  };
}
