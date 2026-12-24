# Tema unico com troca em runtime (inspirado no theme switcher do Omarchy).
#
# Como funciona:
#   - As paletas vivem em ./palettes.nix, no vocabulario do proprio Omarchy
#     (accent / selection / muted / *_background / *_foreground / cores). Isso
#     e deliberado: reimportar temas de la vira copia de arquivo, nao traducao.
#   - Este modulo mapeia esse vocabulario para o que cada app precisa. O mapa
#     esta em `roles` abaixo e e a unica coisa a mexer se um app passar a usar
#     uma cor nova.
#   - O Nix gera TODOS os temas de uma vez no store e o Home Manager publica
#     cada um em ~/.config/themes/<nome>/.
#   - Os apps nao leem o tema direto: leem ~/.config/current-theme, que e um
#     symlink. Trocar de tema e trocar o symlink e mandar reload -- sem
#     rebuild.
#
# Cuidado com caminhos: o `source` do Hyprland e o `@import` do wofi precisam
# ser ABSOLUTOS (motivos documentados em configs/hypr/hyprland.conf e no
# home.file do wofi). A waybar e a excecao em que o relativo funciona.
{ config, lib, pkgs, ... }:

let
  palettes = import ./palettes.nix;
  wallpapers = import ./wallpapers.nix { inherit (pkgs) fetchurl; };
  previews = import ./previews.nix { inherit (pkgs) fetchurl; };

  # Lista de backgrounds do tema, ordenada pelo nome do arquivo -- que e como
  # o Omarchy os numera, entao o primeiro e o default do tema.
  # `dracula` nao tem os do Omarchy: fica com o do usuario, um so.
  wallpapersFor = name:
    let
      base = wallpapers.${name} or [{
        name = "nixos.png";
        file = ../configs/hypr/nixos.png;
      }];
    in lib.sort (x: y: x.name < y.name) (builtins.filter
      (w: !(builtins.elem w.name (wallpapersFora.${name} or [ ]))) base
      ++ (meusWallpapers.${name} or [ ]));

  # Wallpapers proprios (wallhaven), somados aos do Omarchy.
  meusWallpapers = lib.mapAttrs (_: map (name: {
    inherit name;
    file = ../configs/wallpapers + "/${name}";
  })) {
    "osaka-jade" =
      [ "cidade-ciano.jpg" "cidade-pixel.png" "samambaias.jpg" "toquio-noite.jpg" ];
    "tokyo-night" = [ "cidade-azul.jpg" "toquio-anoitecer.jpg" ];
  };

  # Fora da lista: artefatos visiveis de IA.
  wallpapersFora."osaka-jade" = [ "1-glowing-city.webp" ];

  # `dracula` nao tem preview upstream: usa o proprio wallpaper como
  # miniatura. Menos informativo que o mock de UI do Omarchy, mas evita
  # um item sem imagem no meio do seletor.
  previewFor = name:
    previews.${name} or (builtins.head (wallpapersFor name)).file;

  # Estado de runtime: qual background de cada tema foi escolhido, e o
  # hyprpaper.conf gerado a partir disso. Nao pode ficar no store porque e
  # escolha do usuario, feita depois do build.
  wallpaperStateDir = "${config.xdg.stateHome}/theme-wallpaper";
  hyprpaperRuntimeConf = "${config.xdg.stateHome}/hyprpaper/hyprpaper.conf";

  themesDir = "${config.xdg.configHome}/themes";
  currentTheme = "${config.xdg.configHome}/current-theme";
  defaultTheme = "dracula";

  renderTemplate = file: vars:
    builtins.replaceStrings (map (k: "@${k}@") (builtins.attrNames vars))
      (builtins.attrValues vars) (builtins.readFile file);

  # Os overrides de borda do Omarchy nem sempre sao hex: alguns temas trazem a
  # expressao de cor do Hyprland pronta, inclusive gradiente
  # ("rgba(26a269ee) rgba(2ec27eee) 45deg") ou "rgb(1e1e1e)". Envolver isso em
  # rgba(...) gera "rgba(rgba(...)ff)", que o Hyprland rejeita em silencio e
  # cai na borda branca default. So hex ganha o wrapper.
  toHyprColor = v:
    if lib.hasPrefix "#" v then
      "rgba(${lib.removePrefix "#" v}ff)"
    else
      v;

  # --- contraste -----------------------------------------------------------
  # Escolher cor de estado por matiz nao sobrevive a troca de paleta: medindo
  # os 23 temas, `muted` (usado para workspace vazio) ficava abaixo de 2:1
  # contra o fundo em 11 deles, e `red` vs `accent` (ativo vs com janela)
  # ficava abaixo de 1,3:1 em 12. Por isso o vazio passa a ser escolhido por
  # contraste, e o ativo passa a ser pilula preenchida no CSS.
  #
  # A metrica e diferenca de brilho (W3C brightness difference), nao WCAG:
  # WCAG exige pow(x, 2.4) e o Nix nao tem exponenciacao de float. Brilho da
  # para fazer com inteiro puro. O resultado foi conferido depois com WCAG de
  # verdade nos 23 temas.
  hexDigits = {
    "0" = 0; "1" = 1; "2" = 2; "3" = 3; "4" = 4; "5" = 5; "6" = 6; "7" = 7;
    "8" = 8; "9" = 9; "a" = 10; "b" = 11; "c" = 12; "d" = 13; "e" = 14;
    "f" = 15;
  };

  hexByte = s:
    16 * hexDigits.${builtins.substring 0 1 s} + hexDigits.${
      builtins.substring 1 1 s
    };

  brightness = hex:
    let h = lib.toLower (lib.removePrefix "#" hex);
    in (299 * (hexByte (builtins.substring 0 2 h))
      + 587 * (hexByte (builtins.substring 2 2 h))
      + 114 * (hexByte (builtins.substring 4 2 h))) / 1000;

  absDiff = a: b: if a > b then a - b else b - a;

  # Primeiro candidato que se destaca o suficiente do fundo; se nenhum passa,
  # o que mais se destaca. A ordem dos candidatos define a hierarquia visual
  # (do mais discreto ao mais forte), entao o vazio nunca fica mais chamativo
  # que o necessario.
  pickVisible = bg: threshold: candidates:
    let
      bgL = brightness bg;
      diff = c: absDiff (brightness c) bgL;
      ok = lib.filter (c: diff c >= threshold) candidates;
      best = lib.foldl' (a: c: if diff c > diff a then c else a)
        (builtins.head candidates) candidates;
    in if ok != [ ] then builtins.head ok else best;

  # --- mapa de papeis ------------------------------------------------------
  # Traduz a paleta do Omarchy para os nomes que os configs dos apps usam.
  # `orange`/`brown` faltam em alguns temas e os overrides de borda existem em
  # poucos, dai os fallbacks com `or`.
  roles = p: rec {
    # Nomes consumidos por configs/waybar/style.css e configs/wofi/style.css.in
    text = p.bright_foreground;
    surface0 = p.background;
    surface1 = p.selection;
    surface2 = p.muted;
    teal = p.accent; # accent principal: workspaces, icones ativos
    red = p.red;
    green = p.green;
    yellow = p.yellow;
    lavender = p.light_foreground; # borda da pilula do relogio

    # Expostos para a alternancia de cores dos modulos da barra: sem eles
    # sobravam so quatro cores para seis modulos e havia repeticao com um
    # modulo de intervalo.
    blue = p.blue;
    magenta = p.magenta;

    # Workspace vazio: `muted` e a escolha natural, mas em varios temas ele
    # desaparece no fundo. Cai para os foregrounds progressivamente mais
    # fortes ate destacar.
    #
    # Limiar 100 de brilho (0-255) foi calibrado medindo o resultado nos 23
    # temas com WCAG de verdade: deixa o pior caso em 3,6:1 e nenhum tema
    # abaixo de 3:1. Com 60 quatro temas ficavam abaixo de 2,5:1
    # (catppuccin-latte 1,9 e flexoki-light 2,0 entre eles); com 120+ o vazio
    # fica mais chamativo do que precisa e a hierarquia se perde.
    wsEmpty = pickVisible p.background 100 [
      p.muted
      p.dark_foreground
      p.light_foreground
      p.foreground
    ];

    borderActive = p.hyprland_active_border or p.accent;
    borderInactive = p.hyprland_inactive_border or p.muted;
  };

  # --- geradores por app ---------------------------------------------------

  waybarKeys = [
    "text"
    "surface0"
    "surface1"
    "surface2"
    "teal"
    "red"
    "green"
    "yellow"
    "lavender"
    "wsEmpty"
    "blue"
    "magenta"
  ];

  waybarColors = r:
    lib.concatStringsSep "\n"
    (map (k: "@define-color ${k} ${r.${k}};") waybarKeys) + "\n";

  wofiStyle = r:
    renderTemplate ../configs/wofi/style.css.in {
      inherit (r) text surface0 surface1 teal;
    };

  hyprColors = r: ''
    general {
        col.active_border = ${toHyprColor r.borderActive}
        col.inactive_border = ${toHyprColor r.borderInactive}
    }
  '';

  # dunst nao tem `include`, mas le drop-ins de ~/.config/dunst/dunstrc.d/*.conf
  # depois do dunstrc principal -- por isso o tema entra por la e ganha do que
  # estiver no dunstrc gerado pelo Home Manager.
  dunstColors = p: ''
    [global]
        frame_color = "${p.accent}"
        background = "${p.darker_background}"
        foreground = "${p.bright_foreground}"
  '';

  # ANSI do kitty a partir da paleta: preto = fundo escuro, branco = foreground,
  # e os brilhantes nos slots 8-15 como manda o padrao.
  kittyColors = p: ''
    foreground ${p.foreground}
    background ${p.background}
    selection_foreground ${p.bright_foreground}
    selection_background ${p.selection}
    url_color ${p.accent}
    cursor ${p.foreground}
    cursor_text_color background
    active_tab_foreground ${p.background}
    active_tab_background ${p.active_tab_background or p.foreground}
    inactive_tab_foreground ${p.background}
    inactive_tab_background ${p.muted}
    mark1_foreground ${p.background}
    mark1_background ${p.red}
    color0 ${p.dark_background}
    color8 ${p.muted}
    color1 ${p.red}
    color9 ${p.bright_red}
    color2 ${p.green}
    color10 ${p.bright_green}
    color3 ${p.yellow}
    color11 ${p.bright_yellow}
    color4 ${p.blue}
    color12 ${p.bright_blue}
    color5 ${p.magenta}
    color13 ${p.bright_magenta}
    color6 ${p.cyan}
    color14 ${p.bright_cyan}
    color7 ${p.foreground}
    color15 ${p.bright_foreground}
  '';

  # Tema Doom gerado a partir da paleta. Mapear os 23 temas para os ~70 temas
  # prontos do doom-themes daria combinacoes ruins (nao existe catppuccin,
  # everforest nem kanagawa la), enquanto `def-doom-theme` precisa exatamente
  # das cores que a paleta ja tem. O nome do tema e sempre `doom-omarchy`: o
  # arquivo muda por tema, o simbolo nao, entao o config.el nao precisa saber
  # qual tema esta ativo.
  #
  # As triplas sao (grafico, 256 cores, 16 cores); so a primeira importa aqui.
  doomTheme = p:
    let
      # String Nix normal (nao indentada) para poder escrever o quote da lista
      # elisp sem colidir com o delimitador . Sem o quote, `("#hex" ...)`
      # seria avaliado como chamada de funcao. Aspas duplas porque em elisp
      # `'#282a36` seria quote de simbolo, nao string.
      c = hex: "'(\"${hex}\" \"${hex}\" \"white\")";
      orange = p.orange or p.yellow;
    in ''
      ;;; doom-omarchy-theme.el --- gerado por home/themes.nix -*- lexical-binding: t; no-byte-compile: t; -*-
      ;;; Commentary:
      ;;; NAO EDITE. Gerado a partir da paleta do tema atual.
      ;;; Code:

      (require 'doom-themes)

      (def-doom-theme doom-omarchy
        "Tema gerado a partir da paleta do tema ativo do sistema."

        ((bg         ${c p.background})
         (bg-alt     ${c p.dark_background})
         (base0      ${c p.darker_background})
         (base1      ${c p.dark_background})
         (base2      ${c p.lighter_background})
         (base3      ${c p.selection})
         (base4      ${c p.muted})
         (base5      ${c p.dark_foreground})
         (base6      ${c p.foreground})
         (base7      ${c p.light_foreground})
         (base8      ${c p.bright_foreground})
         (fg         ${c p.foreground})
         (fg-alt     ${c p.light_foreground})

         (grey       base4)
         (red        ${c p.red})
         (orange     ${c orange})
         (green      ${c p.green})
         (teal       ${c p.bright_cyan})
         (yellow     ${c p.yellow})
         (blue       ${c p.blue})
         (dark-blue  ${c p.bright_blue})
         (magenta    ${c p.magenta})
         (violet     ${c p.bright_magenta})
         (cyan       ${c p.cyan})
         (dark-cyan  ${c p.bright_cyan})

         ;; categorias obrigatorias
         (accent         ${c p.accent})
         (highlight      accent)
         (vertical-bar   (doom-darken base1 0.1))
         (selection      base3)
         (builtin        orange)
         (comments       base5)
         (doc-comments   (doom-lighten base5 0.25))
         (constants      cyan)
         (functions      green)
         (keywords       magenta)
         (methods        teal)
         (operators      violet)
         (type           violet)
         (strings        yellow)
         (variables      fg)
         (numbers        violet)
         (region         `(,(car base3) ,@(cdr base1)))
         (error          red)
         (warning        yellow)
         (success        green)
         (vc-modified    orange)
         (vc-added       green)
         (vc-deleted     red)

         (modeline-bg     base2)
         (modeline-bg-alt base1)
         (modeline-fg     fg)
         (modeline-fg-alt base5)))

      ;; Sem bloco de faces extra de proposito: doom-themes-base deriva todas
      ;; as faces da paleta acima, e a sintaxe `&override` falhou aqui com
      ;; "wrong-type-argument listp &override" nesta versao do doom-themes.

      (provide-theme 'doom-omarchy)
      ;;; doom-omarchy-theme.el ends here
    '';

  # Miniatura PNG de cada background. Necessaria porque o wofi **nao renderiza
  # webp** -- verificado na tela: no seletor os .jpg apareciam e os .webp
  # ficavam sem imagem -- e a maioria dos backgrounds do Omarchy e webp.
  # O wallpaper em si continua sendo o arquivo original; o hyprpaper le webp.
  # Tema do spotify-player (TUI). A `palette` dele tem as mesmas 18 chaves que
  # o kitty usa -- fundo, frente e as 16 ANSI -- entao o mapeamento e direto.
  #
  # O tema publicado se chama sempre `system`: o arquivo muda por tema, o nome
  # nao, para o app.toml nao precisar saber qual tema esta ativo.
  # Tema do spotify-player (TUI). A `palette` dele pede fundo, frente e as 16
  # ANSI -- as mesmas 18 cores que o kitty usa, entao o mapeamento e o mesmo
  # de `kittyColors` e nao um segundo mapa a manter em sincronia.
  #
  # O tema publicado se chama sempre `system`: o arquivo muda por tema, o nome
  # nao, para o app.toml nao precisar saber qual tema esta ativo.
  spotifyPlayerTheme = p: ''
    # GERADO -- nao edite. Vem do tema ativo do sistema (home/themes.nix).
    [[themes]]
    name = "system"

    [themes.palette]
    background = "${p.background}"
    foreground = "${p.foreground}"
    black = "${p.dark_background}"
    red = "${p.red}"
    green = "${p.green}"
    yellow = "${p.yellow}"
    blue = "${p.blue}"
    magenta = "${p.magenta}"
    cyan = "${p.cyan}"
    white = "${p.foreground}"
    bright_black = "${p.muted}"
    bright_red = "${p.bright_red}"
    bright_green = "${p.bright_green}"
    bright_yellow = "${p.bright_yellow}"
    bright_blue = "${p.bright_blue}"
    bright_magenta = "${p.bright_magenta}"
    bright_cyan = "${p.bright_cyan}"
    bright_white = "${p.bright_foreground}"
  '';

  # Paleta do starship. Declara as cores do tema como uma `palette` e aplica
  # so nos modulos de maior impacto -- diretorio, git e o caractere do prompt.
  # O resto fica no default de proposito: o starship.toml define o prompt
  # inteiro, e redesenhar o prompt nao e o que "integrar o tema" pede.
  #
  # O starship le o config a cada prompt, entao a troca de tema aparece no
  # proximo Enter, sem reiniciar shell.
  starshipConfig = p: ''
    # GERADO -- nao edite. Vem do tema ativo do sistema (home/themes.nix).
    palette = "system"

    # Em ~ o scan de arquivos (para detectar linguagem/projeto) passa dos 30 ms
    # do default e o starship avisa "Scanning current directory timed out" ao
    # abrir o shell. Nao e cache: e o orcamento do scan, ampliado aqui.
    scan_timeout = 200
    command_timeout = 1000

    [palettes.system]
    accent = "${p.accent}"
    muted = "${p.muted}"
    fg = "${p.foreground}"
    red = "${p.red}"
    green = "${p.green}"
    yellow = "${p.yellow}"
    blue = "${p.blue}"
    magenta = "${p.magenta}"

    [directory]
    style = "bold accent"

    [git_branch]
    style = "bold magenta"

    [git_status]
    style = "bold yellow"

    [character]
    success_symbol = "[>](bold green)"
    error_symbol = "[>](bold red)"

    [cmd_duration]
    style = "muted"
  '';

  # Cores do fish (syntax highlighting e pager). O fish 4.3 migrou o tema para
  # ~/.config/fish/conf.d/fish_frozen_theme.fish com hex fixo do Dracula, e
  # por isso o shell nao acompanhava a troca. Este arquivo e carregado por
  # ~/.config/fish/conf.d/theme.fish, que vem depois na ordem alfabetica.
  #
  # O mapeamento reproduz o antigo frozen theme quando aplicado ao `dracula`.
  # Autosuggestion e comentario usam `wsEmpty`, que ja foi escolhido por
  # contraste: `muted` some no fundo em varios temas.
  fishColors = p: r:
    let
      h = lib.removePrefix "#";
      orange = p.orange or p.yellow;
    in ''
      # GERADO -- nao edite. Vem do tema ativo do sistema (home/themes.nix).
      set -g fish_color_normal ${h p.foreground}
      set -g fish_color_command ${h p.cyan}
      set -g fish_color_keyword ${h p.magenta}
      set -g fish_color_param ${h p.blue}
      set -g fish_color_option ${h p.blue}
      set -g fish_color_quote ${h p.yellow}
      set -g fish_color_redirection ${h p.foreground}
      set -g fish_color_end ${h orange}
      set -g fish_color_error ${h p.red}
      set -g fish_color_escape ${h p.magenta}
      set -g fish_color_operator ${h p.green}
      set -g fish_color_comment ${h r.wsEmpty}
      set -g fish_color_autosuggestion ${h r.wsEmpty}
      set -g fish_color_cancel ${h p.red} --reverse
      set -g fish_color_cwd ${h p.green}
      set -g fish_color_cwd_root ${h p.red}
      set -g fish_color_user ${h p.cyan}
      set -g fish_color_host ${h p.blue}
      set -g fish_color_host_remote ${h p.yellow}
      set -g fish_color_status ${h p.red}
      set -g fish_color_valid_path --underline
      set -g fish_color_history_current --bold
      set -g fish_color_match --background=${h p.selection}
      set -g fish_color_search_match --background=${h p.selection}
      set -g fish_color_selection --background=${h p.selection}
      set -g fish_pager_color_completion ${h p.foreground}
      set -g fish_pager_color_description ${h r.wsEmpty}
      set -g fish_pager_color_prefix ${h p.accent} --bold
      set -g fish_pager_color_progress ${h r.wsEmpty}
      set -g fish_pager_color_selected_background --background=${h p.selection}
      set -g fish_pager_color_selected_completion ${h p.bright_foreground}
      set -g fish_pager_color_selected_description ${h p.foreground}
      set -g fish_pager_color_selected_prefix ${h p.accent} --bold
    '';

  # Tema do yazi (gerenciador de arquivos no terminal). So sobrescreve o que
  # da identidade ao tema -- accent em bordas, abas, modo e diretorios; o
  # resto do preset ja usa cores ANSI, que o kitty pinta com a paleta.
  # O yazi le o tema ao abrir: a troca vale para a proxima janela.
  yaziTheme = p: r: ''
    # GERADO -- nao edite. Vem do tema ativo do sistema (home/themes.nix).
    [mgr]
    cwd = { fg = "${p.accent}", bold = true }
    border_style = { fg = "${p.muted}" }
    find_keyword = { fg = "${p.yellow}", bold = true, underline = true }
    find_position = { fg = "${p.magenta}", bold = true }
    marker_copied = { fg = "${p.green}", bg = "${p.green}" }
    marker_cut = { fg = "${p.red}", bg = "${p.red}" }
    marker_marked = { fg = "${p.cyan}", bg = "${p.cyan}" }
    marker_selected = { fg = "${p.yellow}", bg = "${p.yellow}" }
    count_copied = { fg = "${p.background}", bg = "${p.green}" }
    count_cut = { fg = "${p.background}", bg = "${p.red}" }
    count_selected = { fg = "${p.background}", bg = "${p.yellow}" }

    [indicator]
    parent = { fg = "${p.foreground}", bg = "${p.selection}" }
    current = { fg = "${p.bright_foreground}", bg = "${p.selection}", bold = true }
    preview = { underline = true }

    [tabs]
    active = { fg = "${p.background}", bg = "${p.accent}", bold = true }
    inactive = { fg = "${p.accent}", bg = "${p.selection}" }

    [mode]
    normal_main = { fg = "${p.background}", bg = "${p.accent}", bold = true }
    normal_alt = { fg = "${p.accent}", bg = "${p.selection}" }
    select_main = { fg = "${p.background}", bg = "${p.magenta}", bold = true }
    select_alt = { fg = "${p.magenta}", bg = "${p.selection}" }
    unset_main = { fg = "${p.background}", bg = "${p.red}", bold = true }
    unset_alt = { fg = "${p.red}", bg = "${p.selection}" }

    [status]
    perm_sep = { fg = "${r.wsEmpty}" }
    perm_type = { fg = "${p.green}" }
    perm_read = { fg = "${p.yellow}" }
    perm_write = { fg = "${p.red}" }
    perm_exec = { fg = "${p.cyan}" }
    progress_normal = { fg = "${p.accent}", bg = "${p.selection}" }
    progress_error = { fg = "${p.red}", bg = "${p.selection}" }

    [which]
    mask = { bg = "${p.dark_background}" }
    cand = { fg = "${p.accent}" }
    rest = { fg = "${r.wsEmpty}" }
    desc = { fg = "${p.magenta}" }
    separator_style = { fg = "${r.wsEmpty}" }

    [confirm]
    border = { fg = "${p.accent}" }
    title = { fg = "${p.accent}" }

    [spot]
    border = { fg = "${p.accent}" }
    title = { fg = "${p.accent}" }

    [pick]
    border = { fg = "${p.accent}" }
    active = { fg = "${p.magenta}", bold = true }

    [input]
    border = { fg = "${p.accent}" }

    [cmp]
    border = { fg = "${p.accent}" }

    [tasks]
    border = { fg = "${p.accent}" }
    hovered = { fg = "${p.magenta}", bold = true }

    [help]
    on = { fg = "${p.accent}" }
    run = { fg = "${p.magenta}" }
    footer = { fg = "${p.background}", bg = "${p.foreground}" }

    [filetype]
    rules = [
      { mime = "image/*", fg = "${p.yellow}" },
      { mime = "{audio,video}/*", fg = "${p.magenta}" },
      { mime = "application/{zip,rar,7z*,tar,gzip,xz,zstd,bzip*,lzma,compress,archive,cpio,arj,xar,ms-cab*}", fg = "${p.red}" },
      { mime = "application/{pdf,doc,rtf}", fg = "${p.cyan}" },
      { mime = "vfs/{absent,stale}", fg = "${r.wsEmpty}" },
      { url = "*", is = "orphan", bg = "${p.red}" },
      { url = "*", is = "exec", fg = "${p.green}" },
      { url = "*", is = "dummy", bg = "${p.red}" },
      { url = "*/", is = "dummy", bg = "${p.red}" },
      { url = "*/", fg = "${p.blue}", bold = true },
    ]
  '';

  # Cores dos apps GTK4/libadwaita (Nautilus, e de quebra os outros apps
  # libadwaita). Desde o libadwaita 1.6 as cores sao variaveis CSS no :root,
  # e o GTK carrega ~/.config/gtk-4.0/gtk.css com prioridade USER, acima do
  # tema do libadwaita -- entao redefinir as variaveis aqui recolore tudo sem
  # tema GTK customizado. Claro/escuro continua vindo do color-scheme que o
  # theme-switch grava no dconf.
  #
  # O GTK le o gtk.css so ao iniciar o app: a troca vale ao reabrir.
  gtk4Css = p:
    let
      # Texto sobre o accent: escuro se o accent for claro, e vice-versa.
      accentFg =
        if brightness p.accent > 140 then p.darker_background else "#ffffff";
    in ''
      /* GERADO -- nao edite. Vem do tema ativo do sistema (home/themes.nix). */
      :root {
        --accent-color: ${p.accent};
        --accent-bg-color: ${p.accent};
        --accent-fg-color: ${accentFg};
        --destructive-color: ${p.red};
        --destructive-bg-color: ${p.red};
        --success-color: ${p.green};
        --success-bg-color: ${p.green};
        --warning-color: ${p.yellow};
        --warning-bg-color: ${p.yellow};
        --error-color: ${p.red};
        --error-bg-color: ${p.red};

        --window-bg-color: ${p.background};
        --window-fg-color: ${p.foreground};
        --view-bg-color: ${p.background};
        --view-fg-color: ${p.foreground};
        --headerbar-bg-color: ${p.background};
        --headerbar-fg-color: ${p.foreground};
        --headerbar-backdrop-color: ${p.background};
        --sidebar-bg-color: ${p.dark_background};
        --sidebar-fg-color: ${p.foreground};
        --sidebar-backdrop-color: ${p.dark_background};
        --secondary-sidebar-bg-color: ${p.dark_background};
        --secondary-sidebar-fg-color: ${p.foreground};
        --secondary-sidebar-backdrop-color: ${p.dark_background};
        --card-bg-color: ${p.lighter_background};
        --card-fg-color: ${p.foreground};
        --thumbnail-bg-color: ${p.lighter_background};
        --thumbnail-fg-color: ${p.foreground};
        --dialog-bg-color: ${p.background};
        --dialog-fg-color: ${p.foreground};
        --popover-bg-color: ${p.lighter_background};
        --popover-fg-color: ${p.foreground};
        --overview-bg-color: ${p.dark_background};
        --overview-fg-color: ${p.foreground};
      }
    '';

  # Prefs do Zen por tema.
  #
  # `ui.systemUsesDarkTheme` e a pref que o Firefox usa para emular a
  # preferencia do sistema: com 1, as paginas recebem
  # `prefers-color-scheme: dark`. E o que faz site que respeita a media query
  # acompanhar o tema, sem injetar CSS e sem quebrar layout.
  #
  # `browser.theme.content-theme` e `toolbar-theme` usam 0=escuro, 1=claro.
  #
  # LIMITACAO: o Firefox le user.js apenas na inicializacao. Trocar de tema
  # nao muda o navegador ja aberto -- e preciso reiniciar o Zen.
  zenUserJs = p:
    let dark = if p.mode == "light" then "0" else "1";
        contentTheme = if p.mode == "light" then "1" else "0";
    in ''
      // GERADO -- nao edite. Vem do tema ativo do sistema (home/themes.nix).
      user_pref("ui.systemUsesDarkTheme", ${dark});
      user_pref("browser.theme.content-theme", ${contentTheme});
      user_pref("browser.theme.toolbar-theme", ${contentTheme});
      // Necessario para o userChrome.css/userContent.css do tema serem lidos.
      user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);
    '';

  # Mesma fonte da barra (configs/noctalia/config.toml). O nome do arquivo e
  # "GohuFont 14 Nerd Font Mono"; a pilha cai para FiraCode se ela sumir.
  zenFonte =
    ''"GohuFont 14 Nerd Font Mono", "FiraCode Nerd Font Mono", monospace'';

  # Interface do Zen. Sobrescreve as VARIAVEIS de tema em vez de mirar
  # elementos: a Zen reescreve boa parte do chrome, e seletor de elemento
  # quebra a cada atualizacao dela.
  #
  # As --zen-* sao as que valem de fato (zen-styles/zen-theme.css, conferido na
  # 1.24.3b); so com as do Firefox a janela ficava no cinza padrao. O
  # `!important` e necessario porque a Zen grava varias delas inline no :root.
  zenVars = p: ''
      --zen-primary-color: ${p.accent} !important;
      --zen-branding-dark: ${p.background} !important;
      --zen-branding-paper: ${p.foreground} !important;
      --zen-branding-bg: ${p.background} !important;
      --zen-branding-bg-reverse: ${p.foreground} !important;
      --zen-colors-primary: ${p.selection} !important;
      --zen-colors-secondary: ${p.lighter_background} !important;
      --zen-colors-tertiary: ${p.background} !important;
      --zen-colors-hover-bg: ${p.selection} !important;
      --zen-colors-primary-foreground: ${p.foreground} !important;
      --zen-colors-border: ${p.selection} !important;
      --zen-colors-border-contrast: ${p.muted} !important;
      --zen-colors-input-bg: ${p.lighter_background} !important;
      --zen-input-border-color: ${p.muted} !important;
      --zen-dialog-background: ${p.background} !important;
      --zen-in-content-dialog-background: ${p.background} !important;
      --in-content-page-background: ${p.background} !important;
      --in-content-page-color: ${p.foreground} !important;
      --in-content-box-background: ${p.lighter_background} !important;
      --in-content-accent-color: ${p.accent} !important;
      --in-content-primary-button-background: ${p.accent} !important;
      --in-content-primary-button-text-color: ${p.background} !important;
      --background-color-canvas: ${p.background} !important;
      --background-color-box: ${p.lighter_background} !important;
      --text-color: ${p.foreground} !important;
      --link-color: ${p.accent} !important;
      --color-accent-primary: ${p.accent} !important;
      --focus-outline-color: ${p.accent} !important;
  '';

  zenUserChrome = p: ''
    /* GERADO -- nao edite. Vem do tema ativo do sistema (home/themes.nix). */
    :root {
    ${zenVars p}
      --toolbox-textcolor: ${p.foreground} !important;
      --toolbar-color: ${p.foreground} !important;
      --toolbar-text-color: ${p.foreground} !important;
      --toolbar-field-color: ${p.foreground} !important;
      --toolbar-field-focus-color: ${p.foreground} !important;
      --toolbar-field-background-color: ${p.lighter_background} !important;
      --toolbar-field-focus-background-color: ${p.lighter_background} !important;
      --zen-urlbar-background: ${p.background} !important;
      --urlbarView-highlight-background: ${p.selection} !important;
      --urlbarView-highlight-color: ${p.bright_foreground} !important;
      --urlbar-box-bgcolor: ${p.lighter_background} !important;
      --arrowpanel-background: ${p.background} !important;
      --arrowpanel-color: ${p.foreground} !important;
      --arrowpanel-border-color: ${p.muted} !important;
      --panel-background: ${p.background} !important;
      --panel-color: ${p.foreground} !important;
      --panel-border-color: ${p.muted} !important;
      --tab-selected-bgcolor: ${p.selection} !important;
      --tab-selected-textcolor: ${p.bright_foreground} !important;
    }

    /* Janela anonima mantem o fundo proprio da Zen, para dar para distinguir. */
    :root:not([zen-private-window="true"]),
    :root:not([zen-private-window="true"]) .zen-browser-generic-background {
      --zen-main-browser-background: ${p.dark_background} !important;
      --zen-main-browser-background-old: ${p.dark_background} !important;
      --zen-main-browser-background-toolbar: ${p.dark_background} !important;
      --zen-main-browser-background-toolbar-old: ${p.dark_background} !important;
      --zen-themed-toolbar-bg-transparent: ${p.dark_background} !important;
    }

    /* Icones dos sites nas abas sempre em cinza, para nao saltarem sobre o
       tema; a aba ativa (inclusive fixada) so fica mais nitida. */
    .tab-icon-image {
      filter: grayscale(1) opacity(0.7) !important;
      transition: filter 0.15s ease;
    }
    .tabbrowser-tab:is([selected], [multiselected], :hover) .tab-icon-image {
      filter: grayscale(1) !important;
    }
    /* Brilho com a cor do site atras da aba fixada (Essentials) ativa. */
    .tabbrowser-tab .tab-background::after {
      filter: blur(20px) grayscale(1) !important;
    }

    /* A caixa de busca redefine as proprias variaveis nela mesma. */
    .urlbar-background {
      --zen-urlbar-background-base: ${p.background} !important;
      --zen-urlbar-background-transparent: ${p.background} !important;
      outline-color: ${p.muted} !important;
    }

    :root, :root * {
      font-family: ${zenFonte} !important;
    }
  '';

  # Paginas web: nao pintar nada. Uma regra em `html` (mesmo sem !important)
  # vale para todo site que nao define o proprio fundo, e se ele define so o
  # texto (preto) a pagina fica ilegivel: escuro sobre escuro. Ver 23/12/2026.
  #
  # So texto puro, listagem de diretorio, YouTube e WhatsApp recebem a paleta.
  # Os dois sites tem o CSS calculado no build por configs/zen/temas-web.
  zenUserContent = p: ''
    /* GERADO -- nao edite. Vem do tema ativo do sistema (home/themes.nix). */

    @-moz-document media-document(plain), url-prefix(file://) {
      body, pre {
        background-color: ${p.background};
        color: ${p.foreground};
      }
    }

    /* Paginas internas: configuracoes, extensoes, nova aba... */
    @-moz-document url-prefix("about:"), url-prefix("chrome:") {
      :root {
      ${zenVars p}
      }
      :root, :root * {
        font-family: ${zenFonte} !important;
        scrollbar-color: ${p.muted} ${p.background} !important;
      }
    }
  '';

  zenUserContentFile = name: p:
    pkgs.runCommand "${name}-zen-userContent.css" {
      nativeBuildInputs = [ pkgs.nodejs ];
      paleta = builtins.toJSON p;
      base = zenUserContent p;
      passAsFile = [ "paleta" "base" ];
    } ''
      cat "$basePath" > $out
      node ${../configs/zen/temas-web}/gerar.js "$paletaPath" ${lib.escapeShellArg zenFonte} >> $out
    '';

  mkThumb = name: w:
    pkgs.runCommand "thumb-${name}-${w.name}.png" {
      nativeBuildInputs = [ pkgs.imagemagick ];
    } ''
      magick ${w.file} -resize 320x180^ -gravity center -extent 320x180 $out
    '';

  mkTheme = name: p:
    let r = roles p;
    # Parenteses obrigatorios: aplicacao de funcao liga mais forte que `//`,
    # entao `linkFarm "x" {...} // extra` passaria apenas o primeiro attrset
    # e mesclaria o resto no resultado -- o tema saia sem os backgrounds e o
    # build nao reclamava, porque `//` sobre derivation e valido.
    in pkgs.linkFarm "theme-${name}" ({
      "waybar-colors.css" =
        pkgs.writeText "${name}-waybar-colors.css" (waybarColors r);
      "wofi-style.css" = pkgs.writeText "${name}-wofi-style.css" (wofiStyle r);
      "hypr-colors.conf" =
        pkgs.writeText "${name}-hypr-colors.conf" (hyprColors r);
      "kitty-colors.conf" =
        pkgs.writeText "${name}-kitty-colors.conf" (kittyColors p);
      "dunst-colors.conf" =
        pkgs.writeText "${name}-dunst-colors.conf" (dunstColors p);
      "spotify-player-theme.toml" =
        pkgs.writeText "${name}-spotify-player-theme.toml"
        (spotifyPlayerTheme p);
      "starship.toml" =
        pkgs.writeText "${name}-starship.toml" (starshipConfig p);
      "noctalia.json" = ../configs/noctalia/palettes + "/${name}.json";
      "gtk4.css" = pkgs.writeText "${name}-gtk4.css" (gtk4Css p);
      "fish-colors.fish" =
        pkgs.writeText "${name}-fish-colors.fish" (fishColors p r);
      "yazi-theme.toml" =
        pkgs.writeText "${name}-yazi-theme.toml" (yaziTheme p r);
      "zen-user.js" = pkgs.writeText "${name}-zen-user.js" (zenUserJs p);
      "zen-userChrome.css" =
        pkgs.writeText "${name}-zen-userChrome.css" (zenUserChrome p);
      "zen-userContent.css" = zenUserContentFile name p;
      # Nome fixo: `load-theme` procura <simbolo>-theme.el no
      # custom-theme-load-path, que o config.el aponta para o tema atual.
      "doom-omarchy-theme.el" =
        pkgs.writeText "${name}-doom-omarchy-theme.el" (doomTheme p);
      # Nome fixo com .png: o wofi decide como carregar pela extensao, e o
      # seletor monta a lista com um glob simples.
      "preview.png" = previewFor name;
    } // lib.listToAttrs (map (w: {
      # Nomes originais preservados: a numeracao do Omarchy define a ordem, e
      # a extensao importa porque hyprpaper e wofi escolhem o decoder por ela.
      name = "backgrounds/${w.name}";
      value = w.file;
    }) (wallpapersFor name)) // lib.listToAttrs (map (w: {
      name = "thumbs/${w.name}.png";
      value = mkThumb name w;
    }) (wallpapersFor name)) // {
      # Registra se o tema e claro ou escuro; usado por quem precisar decidir
      # variante (GTK, por exemplo) e util para depurar.
      "mode" = pkgs.writeText "${name}-mode" "${p.mode}\n";
    });

  themeNames = builtins.attrNames palettes;

  # --- switcher de runtime -------------------------------------------------

  # Aplica o wallpaper do tema atual: escolhe o arquivo (lembrado por tema, ou
  # o primeiro da lista), gera o hyprpaper.conf em runtime e sobe o hyprpaper.
  #
  # O config e gerado aqui, e nao no store, porque a escolha do usuario vem
  # depois do build. O hyprpaper 0.8.4 nao tem request de IPC para trocar
  # wallpaper -- todo `hyprctl hyprpaper ...` responde "invalid hyprpaper
  # request" -- entao a troca e por reinicio, com `setsid --fork` (com `&` o
  # processo morre junto com o script que o chamou).
  applyWallpaper = pkgs.writeShellApplication {
    name = "apply-wallpaper";
    runtimeInputs = with pkgs; [ coreutils procps hyprpaper util-linux ];
    text = ''
      current=${lib.escapeShellArg currentTheme}
      state_dir=${lib.escapeShellArg wallpaperStateDir}
      conf=${lib.escapeShellArg hyprpaperRuntimeConf}

      theme="$(basename "$(readlink "$current")")"
      bg_dir="$current/backgrounds"

      if [ ! -d "$bg_dir" ]; then
        echo "tema $theme sem diretorio de backgrounds" >&2
        exit 1
      fi

      # Glob em vez de `ls`: o shellcheck do writeShellApplication rejeita
      # `ls` em substituicao de comando (SC2012) e o glob nao quebra com
      # nome estranho. Os itens sao symlinks para o store, entao -e basta.
      list_bgs() {
        local f
        for f in "$bg_dir"/*; do
          [ -e "$f" ] || continue
          basename "$f"
        done | sort
      }

      chosen=""
      if [ -f "$state_dir/$theme" ]; then
        candidate="$(cat "$state_dir/$theme")"
        [ -e "$bg_dir/$candidate" ] && chosen="$candidate"
      fi
      [ -n "$chosen" ] || chosen="$(list_bgs | head -1)"
      if [ -z "$chosen" ]; then
        echo "nenhum background em $bg_dir" >&2
        exit 1
      fi

      mkdir -p "$(dirname "$conf")"
      printf 'wallpaper {\n  monitor =\n  path = %s\n  fit_mode = cover\n}\n\nsplash = false\n' \
        "$bg_dir/$chosen" > "$conf"

      pkill -x hyprpaper || true
      setsid --fork hyprpaper --config "$conf" >/dev/null 2>&1 || true
    '';
  };

  # Seletor de wallpaper do tema atual. Sem argumento abre o seletor visual com
  # os backgrounds do tema como miniatura; `--next` cicla. A escolha e lembrada
  # por tema, entao voltar a um tema recupera o wallpaper que estava nele.
  wallpaperSwitch = pkgs.writeShellApplication {
    name = "wallpaper-switch";
    runtimeInputs = with pkgs; [ coreutils wofi libnotify applyWallpaper ];
    text = ''
      current=${lib.escapeShellArg currentTheme}
      state_dir=${lib.escapeShellArg wallpaperStateDir}

      theme="$(basename "$(readlink "$current")")"
      bg_dir="$current/backgrounds"
      # Glob em vez de `ls`: o shellcheck do writeShellApplication rejeita
      # `ls` em substituicao de comando (SC2012) e o glob nao quebra com
      # nome estranho. Os itens sao symlinks para o store, entao -e basta.
      list_bgs() {
        local f
        for f in "$bg_dir"/*; do
          [ -e "$f" ] || continue
          basename "$f"
        done | sort
      }

      cur=""
      [ -f "$state_dir/$theme" ] && cur="$(cat "$state_dir/$theme")"
      [ -n "$cur" ] || cur="$(list_bgs | head -1)"

      choice="''${1:-}"

      if [ "$choice" = "--next" ]; then
        # Proximo da lista, voltando ao inicio no fim.
        choice="$(list_bgs | awk -v c="$cur" '
          { a[NR] = $0 }
          END {
            for (i = 1; i <= NR; i++)
              if (a[i] == c) { print a[(i % NR) + 1]; exit }
            print a[1]
          }')"
      elif [ -z "$choice" ]; then
        # Lista vertical de proposito: com `columns` > 1 o wofi carrega imagem
        # so na primeira fileira e reordena os itens.
        menu=""
        for f in "$bg_dir"/*; do
          b="$(basename "$f")"
          label="$b"
          [ "$b" = "$cur" ] && label="$b  (atual)"
          # A miniatura e sempre PNG: o wofi nao renderiza webp.
          menu="$menu''${menu:+
}img:$current/thumbs/$b.png:text:$label"
        done

        # Mesmo motivo do theme-switch: a saida vem como
        # "img:/caminho/thumb.png:text:1-foo.jpg".
        choice="$(printf '%s\n' "$menu" | wofi --dmenu --allow-images \
          --define image_size=120 --width 900 --height 700 \
          --prompt "Wallpaper ($theme)..." \
          | sed -e 's/^img:.*:text://' -e 's/  (atual)$//')" || exit 0
      fi

      [ -n "$choice" ] || exit 0

      if [ ! -e "$bg_dir/$choice" ]; then
        echo "background desconhecido em $theme: $choice" >&2
        echo "disponiveis:" >&2
        list_bgs >&2
        exit 1
      fi

      mkdir -p "$state_dir"
      printf '%s\n' "$choice" > "$state_dir/$theme"
      apply-wallpaper

      notify-send -a wallpaper-switch "Wallpaper: $choice" "Tema $theme."
    '';
  };

  themeSwitch = pkgs.writeShellApplication {
    name = "theme-switch";
    runtimeInputs = with pkgs; [
      coreutils wofi libnotify procps hyprland dunst emacs dconf fish
      applyWallpaper
    ];
    text = ''
      themes_dir=${lib.escapeShellArg themesDir}
      current=${lib.escapeShellArg currentTheme}
      available=${lib.escapeShellArg (lib.concatStringsSep "\n" themeNames)}

      name="''${1:-}"

      # Sem argumento: seletor visual. Cada linha vira "img:<preview>:text:<nome>",
      # que o wofi renderiza como miniatura + rotulo com --allow-images.
      #
      # Lista vertical de proposito: com `columns` > 1 o wofi carrega imagem so
      # na primeira fileira e reordena os itens, entao o grid nao serve.
      # O tema ativo vem marcado e o prefixo e removido depois da escolha.
      if [ -z "$name" ]; then
        current_name="$(basename "$(readlink "$current")" 2>/dev/null || echo "")"
        menu=""
        for t in $available; do
          label="$t"
          [ "$t" = "$current_name" ] && label="$t  (atual)"
          menu="$menu''${menu:+
}img:$themes_dir/$t/preview.png:text:$label"
        done

        # O wofi em --dmenu devolve a LINHA INTEIRA, nao so a parte de texto:
        # "img:/caminho/preview.png:text:nord". Sem tirar o prefixo, o nome do
        # tema vira a linha toda, o diretorio nao existe e o script sai com
        # erro -- que, vindo de um bind, nao aparece em lugar nenhum.
        name="$(printf '%s\n' "$menu" | wofi --dmenu --allow-images \
          --define image_size=120 --width 900 --height 700 \
          --prompt 'Tema...' \
          | sed -e 's/^img:.*:text://' -e 's/  (atual)$//')" || exit 0
      fi
      [ -n "$name" ] || exit 0

      if [ ! -d "$themes_dir/$name" ]; then
        echo "tema desconhecido: $name" >&2
        echo "disponiveis:" >&2
        printf '  %s\n' "$available" >&2
        exit 1
      fi

      ln -sfn "$themes_dir/$name" "$current"

      # Reloads: cada app tem seu proprio mecanismo e nenhum precisa reiniciar.
      # O `|| true` e proposital -- app fechado nao e erro de troca de tema.
      pkill -SIGUSR2 waybar || true   # waybar: recarrega CSS
      noctalia msg config-reload >/dev/null 2>&1 || true
      pkill -SIGUSR1 kitty  || true   # kitty: recarrega kitty.conf
      # fish: mudar uma variavel universal avisa todas as sessoes abertas, e o
      # handler em conf.d/theme.fish recarrega as cores do tema atual.
      fish -c 'set -U __theme_serial (random)' >/dev/null 2>&1 || true
      hyprctl reload >/dev/null 2>&1 || true

      # Wallpaper: delegado, para o theme-switch e o wallpaper-switch nao
      # terem duas logicas divergentes de qual arquivo aplicar.
      apply-wallpaper || true
      dunstctl reload >/dev/null 2>&1 || true

      # GTK: os apps libadwaita/GTK4 leem color-scheme do dconf em runtime,
      # entao um tema claro deixa de vir com dialogos escuros. O `mode` de
      # cada tema esta no proprio diretorio do tema.
      # `dconf write` em vez de `gsettings set`: o gsettings exige o schema
      # org.gnome.desktop.interface no XDG_DATA_DIRS do processo e falhava com
      # "Nenhum esquema instalado" dentro deste script, sem que o `|| true`
      # deixasse isso aparecer. O dconf escreve a chave direto.
      #
      # Isso cobre apps GTK4/libadwaita, que leem a chave em runtime. Apps
      # GTK3 leem gtk-application-prefer-dark-theme do settings.ini, que e
      # estatico, e por isso nao acompanham a troca.
      if [ "$(cat "$current/mode" 2>/dev/null)" = "light" ]; then
        scheme=prefer-light
      else
        scheme=prefer-dark
      fi
      dconf write /org/gnome/desktop/interface/color-scheme "'$scheme'" || true

      # Emacs: reavalia o arquivo do tema (o simbolo e o mesmo, o conteudo
      # mudou) e aplica. Silencioso se nao houver daemon rodando.
      emacsclient --eval "(progn (load-file \"$current/doom-omarchy-theme.el\") (load-theme 'doom-omarchy t))" \
        >/dev/null 2>&1 || true

      # A notificacao vem depois do reload do dunst, senao ela mesma sai com a
      # moldura do tema anterior.
      notify-send -a theme-switch "Tema: $name" \
        "Waybar, kitty, fish, wofi, dunst, Emacs, GTK, wallpaper e bordas atualizados."
    '';
  };

  themeCurrent = pkgs.writeShellApplication {
    name = "theme-current";
    runtimeInputs = with pkgs; [ coreutils ];
    text = ''
      # readlink sem -f de proposito: -f resolve a cadeia inteira ate o
      # /nix/store e imprimiria "<hash>-theme-dracula" em vez de "dracula".
      basename "$(readlink ${lib.escapeShellArg currentTheme})"
    '';
  };

  themeList = pkgs.writeShellApplication {
    name = "theme-list";
    runtimeInputs = with pkgs; [ coreutils ];
    text = ''
      current="$(basename "$(readlink ${lib.escapeShellArg currentTheme})")"
      for t in ${lib.concatStringsSep " " themeNames}; do
        if [ "$t" = "$current" ]; then echo "* $t"; else echo "  $t"; fi
      done
    '';
  };

in {
  home.packages =
    [ themeSwitch themeCurrent themeList wallpaperSwitch applyWallpaper ];

  # Caminho absoluto e fora do store: o import precisa resolver o tema atual
  # quando o app abre, nao o do build.
  gtk.gtk4.extraCss = ''
    @import url("file://${currentTheme}/gtk4.css");
  '';

  # Publica todos os temas: ~/.config/themes/<nome>/{waybar-colors.css,...}
  home.file = lib.listToAttrs (map (name: {
    name = ".config/themes/${name}";
    value = { source = mkTheme name palettes.${name}; };
  }) themeNames) // {
    # Symlink FORA do store: precisa apontar para o caminho do tema atual e
    # ser resolvido pelo dunst na leitura, nao congelado no store em build
    # time. Prefixo 50- para ordenar depois do dunstrc principal.
    # O bat usa o tema `ansi`, que le as cores ANSI do proprio terminal. Como
    # o kitty ja acompanha o tema, o bat acompanha de graca -- sem gerar um
    # .tmTheme por paleta nem rodar `bat cache --build` na ativacao.
    ".config/bat/config".text = ''
      --theme=ansi
    '';

    # Symlink fora do store: o starship le o config a cada prompt, entao a
    # troca de tema aparece no proximo Enter.
    ".config/starship.toml".source =
      config.lib.file.mkOutOfStoreSymlink "${currentTheme}/starship.toml";

    # Symlink FORA do store, pelo mesmo motivo do drop-in do dunst: precisa
    # resolver pelo tema atual na leitura. O app.toml do spotify-player nao e
    # gerenciado por este repo; para usar isto, ele precisa ter
    # `theme = "system"`.
    ".config/spotify-player/theme.toml".source =
      config.lib.file.mkOutOfStoreSymlink
      "${currentTheme}/spotify-player-theme.toml";

    # Nome fixo `theme.fish`: os conf.d sao lidos em ordem alfabetica, entao
    # este vem depois do fish_frozen_theme.fish (se ainda existir) e ganha.
    # As cores vem por `source` do tema atual, nao por symlink, para o handler
    # poder recarregar na troca sem reabrir o shell.
    ".config/fish/conf.d/theme.fish".text = ''
      # GERADO por home/themes.nix -- nao edite.
      status is-interactive; or return
      set -l __theme_file ${currentTheme}/fish-colors.fish
      test -r $__theme_file; and source $__theme_file
      function __theme_reload --on-variable __theme_serial
          set -l f ${currentTheme}/fish-colors.fish
          test -r $f; and source $f
          commandline -f repaint 2>/dev/null
      end
    '';

    # Mesmo motivo do starship: o yazi le o tema ao abrir.
    ".config/yazi/theme.toml".source =
      config.lib.file.mkOutOfStoreSymlink "${currentTheme}/yazi-theme.toml";

    ".config/dunst/dunstrc.d/50-theme.conf".source =
      config.lib.file.mkOutOfStoreSymlink
      "${currentTheme}/dunst-colors.conf";
  };

  # O symlink e estado de runtime, nao pode ser gerenciado pelo Home Manager
  # (senao a troca seria desfeita no proximo switch). Criado so se faltar.
  #
  # O reload no fim garante que a ativacao termine com a sessao consistente:
  # waybar e kitty seguem com o CSS/conf que leram ao iniciar, e o Hyprland
  # precisa reler o `source` do tema. Tudo com `|| true` porque ativacao fora
  # de sessao grafica e normal.
  home.activation.currentThemeDefault =
    lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      if [ ! -e ${lib.escapeShellArg currentTheme} ]; then
        run ln -sfn ${lib.escapeShellArg "${themesDir}/${defaultTheme}"} \
          ${lib.escapeShellArg currentTheme}
      fi

      run ${pkgs.procps}/bin/pkill -SIGUSR2 waybar || true
      run ${pkgs.procps}/bin/pkill -SIGUSR1 kitty || true
      run ${pkgs.hyprland}/bin/hyprctl reload > /dev/null 2>&1 || true

      # Wallpaper do tema, via o mesmo caminho do switcher. Sem isso a sessao
      # fica com o hyprpaper que leu um config que pode nem existir mais.
      run ${applyWallpaper}/bin/apply-wallpaper > /dev/null 2>&1 || true

      # Zen: liga o perfil ao tema atual. O caminho do perfil e lido do
      # profiles.ini em vez de fixado -- ele tem espaco e parenteses no nome
      # ("ajei92g8.Default (release)") e muda se o perfil for recriado.
      #
      # So cria o symlink se nao houver arquivo real no lugar: nao sobrescreve
      # user.js escrito a mao.
      zen_profile="$(
        ${pkgs.gawk}/bin/awk -F= '
          /^\[Profile/ { p=""; d=0 }
          /^Path=/      { p=$2 }
          /^Default=1/  { if (p != "") { print p; exit } }
        ' ${lib.escapeShellArg "${config.home.homeDirectory}/.zen/profiles.ini"} 2>/dev/null
      )"

      if [ -n "$zen_profile" ]; then
        zen_dir=${lib.escapeShellArg "${config.home.homeDirectory}/.zen"}/"$zen_profile"
        if [ -d "$zen_dir" ] && [ ! -e "$zen_dir/user.js" -o -L "$zen_dir/user.js" ]; then
          run ln -sfn ${lib.escapeShellArg "${currentTheme}/zen-user.js"} \
            "$zen_dir/user.js"
        fi

        # chrome/ ja existe com o zen-themes.css da propria Zen; estes dois
        # arquivos nao existiam, entao nada e sobrescrito.
        run mkdir -p "$zen_dir/chrome"
        for f in userChrome userContent; do
          if [ ! -e "$zen_dir/chrome/$f.css" ] || [ -L "$zen_dir/chrome/$f.css" ]; then
            run ln -sfn \
              ${lib.escapeShellArg currentTheme}/"zen-$f.css" \
              "$zen_dir/chrome/$f.css"
          fi
        done
      fi
    '';
}
