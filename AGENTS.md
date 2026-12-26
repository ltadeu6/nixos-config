# AGENTS.md

Guia operacional para agentes trabalhando neste repositorio.

Este arquivo deve refletir o estado atual do repo. Se a estrutura mudar, atualize este documento junto.

## Objetivo do repo

- Este repo contem a configuracao pessoal de NixOS e Home Manager da maquina `Nixos`.
- O setup e especifico para o usuario `ltadeu6` e para os hosts versionados neste repo; nao trate este repo como template generico sem adaptar usuario, host, mounts, rede e segredos.
- O flake principal gera `nixosConfigurations.Nixos`, `nixosConfigurations.NixOracle` e `nixosConfigurations.NixOracle2`.
- O Home Manager esta embutido no modulo NixOS; nao existe fluxo separado de `home-manager switch`.

## Regras gerais para agentes

- Priorize mudancas pequenas, simples e revisaveis.
- Nao edite `hosts/Nixos/hardware-configuration.nix` sem pedido explicito.
- Nao imprima segredos, tokens, chaves, conteudo de arquivos `.age` ou valores vindos de `/run/agenix/*`.
- Prefira editar a fonte de verdade declarativa, nao o arquivo gerado em `~/.config`, `/etc` ou `/run`.
- Se um comportamento e gerado por Home Manager ou NixOS, altere o modulo que gera o arquivo, nao o arquivo final.
- Ao adicionar servicos, habilite apenas o necessario e documente dependencias novas neste arquivo.
- Antes de remover um arquivo de `configs/`, confirme se ele ainda e referenciado por `home/ltadeu6.nix` ou `hosts/Nixos/configuration.nix`.

## Mapa rapido do repo

- `flake.nix`: entrada principal do flake, inputs e wiring dos modulos.
- `flake.lock`: lockfile dos inputs do flake.
- `hosts/Nixos/configuration.nix`: modulo principal do sistema.
- `hosts/Nixos/hardware-configuration.nix`: hardware, filesystem e driver de video; gerado pelo NixOS.
- `hosts/NixOracle/configuration.nix`: modulo minimo do VPS `NixOracle`.
- `hosts/NixOracle/hardware-configuration.nix`: placeholder para o hardware do VPS; substitua pelo gerado no host.
- `hosts/NixOracle2/configuration.nix`: modulo minimo do segundo VPS Always Free `NixOracle2`; hoje so SSH, sem servicos.
- `hosts/NixOracle2/hardware-configuration.nix`: hardware do host. Gerado pelo `nixos-infect` e **corrigido a mao** — o bloco que declara `/boot` e o que faz a maquina bootar; ver "A armadilha do /boot" no fim deste arquivo antes de editar.
- `home/ltadeu6.nix`: modulo principal do Home Manager do usuario.
- `home/openclaw.nix`: modulo opcional do OpenClaw; so entra se `enableOpenClaw = true` em `flake.nix`.
- `home/themes.nix`: mapeia a paleta do tema ativo para os configs de cada app e define o theme switcher; importado por `home/ltadeu6.nix`.
- `home/palettes.nix`: **gerado** -- as 23 paletas (22 do Omarchy + `dracula`) no vocabulario do `colors.toml` do Omarchy. Nao edite a mao.
- `home/wallpapers.nix`: **gerado** -- os 92 backgrounds dos 22 temas do Omarchy, baixados e verificados pelo Nix (~52 MB, nao versionados). Nao edite a mao.
- `home/previews.nix`: **gerado** -- o `preview.png` de cada tema, usado como miniatura no seletor visual. Nao edite a mao.
- `pkgs/`: pacotes locais chamados via `callPackage` (hoje so `sysex-controls.nix`).
- `home/noctalia.nix`: barra, notificacoes, menu e dock (Noctalia), servico `noctalia` e wrapper do Soloist; ver "Noctalia".
- `home/nc-tarefas.nix`: servicos `nc-tarefas` e `claude-rc` e comando `nc-tarefa`; ver "Tarefas do Nextcloud".
- `home/agentes.nix` + `configs/agentes/`: agentes pessoais fixos e comando `agente`; ver "Agentes pessoais".
- `home/central.nix` + `configs/central/`: servico `central-pc`, usado pelo app Central; ver "Central do celular".
- `configs/nc-tarefas/`: script do vigia (`nc-tarefa.py`) e instrucoes do agente lancado (`instrucoes-agente.md`).
- `home/tf2-cfg.nix`: instala no TF2 o mastercomfig (`.vpk` baixados com versao e hash fixos) e os cfgs de `configs/tf2/`; importado por `home/ltadeu6.nix`. Ver "TF2 / cfgs e binds".
- `configs/tf2/overrides/`: fontes de verdade dos cfgs do TF2 (autoexec, modules do mastercomfig e binds por classe).
- `configs/tf2/comfig-custom/`: preset e lista de addons do mastercomfig.
- `configs/hypr/`: fontes de verdade do Hyprland e asset do wallpaper.
- Sunshine (em `hosts/Nixos/configuration.nix`): transmite a tela para o Moonlight no Pixel; servico de usuario `sunshine`, iniciado pelo `exec-once` do Hyprland.
- `configs/noctalia/`: config, paletas e plugins locais do Noctalia.
- `configs/zen/temas-web/`: gera no build o CSS do YouTube e do WhatsApp no Zen (copia MIT do noctalia-webapp-theme + `gerar.js`); usado por `home/themes.nix`.
- `configs/waybar/`: configs e scripts do Waybar (desligada; `air_control.py` ainda e usado pelo Noctalia).
- `configs/doom/`: configuracao do Doom Emacs versionada no repo.
- `configs/home-assistant/`: scripts auxiliares consumidos por servicos do host para alimentar o Home Assistant.
  - `configs/home-assistant/codex_status.py`: exportador do status web do Codex/ChatGPT para o Home Assistant, com fallback para logs locais.
  - `configs/home-assistant/ui-lovelace.yaml`: dashboard principal do Home Assistant em YAML.
- `configs/wofi/`: configuracao e tema do launcher Wofi; o `style.css.in` e template de tema, nao CSS final.
- `hosts/Nixos/libvirt/`: XMLs versionados de VMs locais usadas no host `Nixos`.
- `secrets/secrets.nix`: regras do agenix.
- `secrets/*.age`: segredos criptografados.
- `deploy-oracle.sh`: script de deploy do NixOracle com snapshot automatica pre-deploy.
- `openclaw/documents/`: documentos consumidos pelo modulo opcional do OpenClaw.
- `.codex/`: metadata local de ferramentas/agentes; nao faz parte da configuracao do sistema.
- `README.md`: resumo humano do repo; o `AGENTS.md` deve ser mais preciso para trabalho automatizado.

## Topologia de rede

| Host | IP local | IP publico | Tailscale |
|------|----------|------------|-----------|
| `Nixos` (maquina local) | `192.168.1.150` | — | `100.64.0.0` |
| `NixOracle` (VPS) | — | `204.216.130.111` | `100.64.0.1` |
| `NixOracle2` (VPS Always Free 2) | — | `144.33.9.33` (efemero) | — |
| `Pixel 7a` | — | — | `100.64.0.2` |
| `win11` (VM GNOME Boxes) | DHCP em `192.168.122.0/24` | — | `100.90.206.104` |

SSH para o VPS: `root@tadix.dev` ou `root@100.64.0.1` (Tailscale).
SSH para a VM Windows: `ssh win11` via alias gerado pelo Home Manager, equivalente a `ssh user@win11`.

## Inputs do flake e dependencias externas

### Inputs declarados em `flake.nix`

- `nixpkgs`: canal principal `nixos-26.05`.
- `nixpkgs-unstable`: canal `nixos-unstable`, exposto via overlay como `pkgs.unstable`.
- `home-manager`: `release-26.05`, seguindo o `nixpkgs` principal.
- `agenix`: gerenciamento de segredos.
- `nix-openclaw`: overlay e modulo opcional do OpenClaw.

### Como o flake e montado hoje

- O sistema alvo e `x86_64-linux`.
- A flag local `enableOpenClaw` esta `false` em `flake.nix`.
- Mesmo com `home/openclaw.nix` e `openclaw/documents/` no repo, eles nao entram na avaliacao enquanto `enableOpenClaw` continuar `false`.
- O overlay injeta:
  - `nix-openclaw.overlays.default`
  - override em `openclaw`
  - override em `openclaw-gateway`
  - `pkgs.unstable`

## Fonte de verdade por area

### Sistema

- Fonte principal: `hosts/Nixos/configuration.nix`
- Nao edite arquivos em `/etc`, `/run/current-system`, `/run/agenix` ou servicos gerados; todos sao outputs.

### Hardware

- Fonte principal: `hosts/Nixos/hardware-configuration.nix`
- Este arquivo contem mounts e driver de video. Caminhos absolutos ali sao esperados e nao devem ser "corrigidos" sem pedido explicito.

### Home Manager

- Fonte principal: `home/ltadeu6.nix`
- O Home Manager publica arquivos em `~/.config` a partir de `configs/` ou gera alguns deles inline.

### Libvirt / GNOME Boxes

- `hosts/Nixos/libvirt/win11-3.xml` registra a VM Windows 11 usada pelo GNOME Boxes.
- A VM deve permanecer em `qemu:///session`; migrar para `qemu:///system` faz ela sair do fluxo normal do GNOME Boxes.
- A interface de rede da VM usa `type='bridge'` com `source bridge='virbr0'` para dar IP em `192.168.122.0/24` e permitir SSH direto do host.
- A VM tambem esta no Tailscale como `win11` (`100.90.206.104` no estado atual), entao prefira `ssh win11` quando o alias do Home Manager estiver aplicado.
- O alias SSH fica em `programs.ssh.matchBlocks.win11` em `home/ltadeu6.nix`; nao edite `~/.ssh/config` diretamente.
- O disco principal ainda usa SATA e a rede libvirt ainda usa `rtl8139`; migrar para VirtIO pode melhorar desempenho, mas so faca isso apos confirmar/instalar os drivers VirtIO dentro do Windows.
- Nao reintroduza `passt` ou `portForward` nesse XML sem um motivo explicito; a configuracao atual depende de `qemu-bridge-helper` e de `/etc/qemu/bridge.conf` permitindo `virbr0`.
- Para aplicar alteracoes nesse XML: `virsh --connect qemu:///session define hosts/Nixos/libvirt/win11-3.xml`.
- Controle remoto da VM (tela, PowerShell, Excel/VBA/Power Query/Data Model, add-in
  Claude for Excel, agentes Claude Code no Windows): skill de usuario `windows-vm` em
  `~/.claude/skills/windows-vm/` (CLI `bin/winvm`), fora deste repo. Ela instala
  helpers em `C:\agent` na VM e a tarefa agendada `agent-gui`, que roda scripts na
  sessao interativa (o SSH cai na sessao 0, sem desktop).
- O alias `ssh win11` forca `RemoteCommand powershell` + TTY; para comandos
  nao interativos use `-o RemoteCommand=none -o RequestTTY=no`.

### Hyprland / wallpaper

- `configs/hypr/hyprland.conf` e a fonte de verdade do Hyprland.
- `configs/hypr/nixos.png` e o asset versionado do wallpaper.
- `~/.config/hypr/hyprpaper.conf` nao existe mais: o hyprpaper e iniciado com
  `--config ~/.config/current-theme/hyprpaper.conf`, gerado por tema em
  `home/themes.nix`.
- `~/.config/hypr/nixos.png` e publicado pelo Home Manager a partir de
  `configs/hypr/nixos.png` e e o wallpaper do tema `dracula`.
- `~/.config/hypr/scripts/screenshot-active-window.sh` e gerado inline por `home/ltadeu6.nix`.
- O comentario de cabecalho "AUTOGENERATED HYPR CONFIG" em `configs/hypr/hyprland.conf` e legado; apesar disso, o arquivo versionado no repo e a fonte real.

### Waybar

- Fontes de verdade:
  - `configs/waybar/config`
  - `configs/waybar/style.css`
  - `configs/waybar/air_control.py`
  - `configs/waybar/launch.sh`
  - `configs/waybar/switch_sink.sh`
  - `configs/waybar/spotify_status.sh`
- Esses arquivos sao publicados em `~/.config/waybar/` pelo Home Manager.

### Doom Emacs

- Fontes de verdade:
  - `configs/doom/config.el`
  - `configs/doom/init.el`
  - `configs/doom/packages.el`
- Nao existe `configs/doom/config.org` no estado atual do repo.
- `configs/doom/custom.el` nao e versionado; trate customizacoes locais geradas pelo Emacs como fora do escopo do repo.

### Wofi

- Fontes de verdade:
  - `configs/wofi/config`
  - `configs/wofi/style.css.in` (template; `@chave@` vem da paleta em `home/themes.nix`)
  - `configs/wofi/menu`
  - `configs/wofi/menu.css`

### OpenClaw

- `home/openclaw.nix` e a fonte do modulo Home Manager do OpenClaw.
- `openclaw/documents/` so importa quando `enableOpenClaw = true`.
- Nao altere `openclaw/documents/` achando que isso afetara o sistema atual sem antes verificar se o modulo esta habilitado.

### Servicos locais (maquina Nixos)

| Servico | URL / Porta | Notas |
|---------|-------------|-------|
| Home Assistant | `http://localhost:8123` | Token em `~/.config/secrets/ha_token` (nao e agenix) |
| Ollama | `http://127.0.0.1:11434` | CUDA, `OLLAMA_CONTEXT_LENGTH=64000` |
| Open WebUI | `http://localhost:8080` | Interface web para Ollama |
| JupyterHub | porta `8000` | Desabilitado por padrao |

### Ollama / modelos locais

- Fonte principal: `services.ollama` em `hosts/Nixos/configuration.nix`.
- Endpoint: `http://127.0.0.1:11434`
- `OLLAMA_CONTEXT_LENGTH=64000` — nao reduza para 8k; quebra prompts grandes com schemas de ferramentas.
- Modelos sincronizados hoje:
  - `gemma4:e4b` — preferido para agentes
  - `gpt-oss:20b` — candidato para agentes executores locais
  - `qwen2.5-coder:7b` — chat/codigo, baixa confiabilidade para tool-calling

## Estrutura funcional atual

### `hosts/Nixos/configuration.nix`

Este modulo concentra:

- Variaveis locais do host:
  - `username = "ltadeu6"`
  - `homeDir = "/home/${username}"`
- `agenix`:
  - identidade em `${homeDir}/.ssh/id_ed25519`
  - segredos opcionais via `builtins.pathExists`
- `nix.settings`:
  - `nix-command`
  - `flakes`
  - `auto-optimise-store`
  - cache CUDA extra
- boot:
  - `systemd-boot`
  - Plymouth
  - kernel params silenciosos
  - `vhba`
- rede:
  - host `Nixos`
  - `networkmanager`
  - firewall desabilitado
  - IP estatico em `enp4s0`
  - gateway e DNS fixos
  - `extraHosts` com alias `vps`
  - bloco WireGuard comentado
- locale:
  - timezone `America/Sao_Paulo`
  - locale `pt_BR.UTF-8`
  - keymap `br-abnt2`
- programas habilitados:
  - `cdemu`
  - `gamescope`
  - `virt-manager`
  - `gnupg.agent`
  - `nautilus-open-any-terminal`
  - `fish`
  - `hyprland`
  - `neovim`
  - `nix-ld`
  - `dconf`
  - `kdeconnect`
  - `steam`
  - `starship`
  - `java`
  - `htop`
  - `git`
  - `gamemode`
  - `firefox`
- servicos habilitados:
  - `fstrim`
  - `home-assistant`
  - `dbus`
  - `displayManager.gdm`
  - `gvfs`
  - `gnome.gnome-keyring`
  - `udisks2`
  - `flatpak`
  - `openssh`
  - `emacs`
  - `printing`
  - `pipewire`
- servicos atualmente declarados mas desabilitados:
  - `mysql`
  - `terraria`
  - `minecraft-server`
  - `jupyterhub`
- audio e input:
  - `services.pulseaudio.enable = false`
  - `pipewire` com ALSA, Pulse e JACK
  - `pipewire`, `pipewire-pulse` e `wireplumber` (servicos de usuario) com
    `restartIfChanged = false`: um switch, inclusive o `nix-flake-update`
    automatico, nao reinicia o audio no meio da sessao; a versao nova vale no
    proximo login. Os sockets nao precisam disso: o `switch-to-configuration`
    so os derruba junto com o servico.
  - `security.rtkit.enable = true`
  - `hardware.uinput.enable = true`
  - `hardware.bluetooth.enable = true`
- automacoes do sistema:
  - perfil `/etc/profile.d/openai.sh`
  - perfil `/etc/profile.d/openclaw.sh`
  - `nix-flake-update` timer/service
  - `flatpak-update` timer/service
  - `nix.gc` semanal
- usuario:
  - `users.users.ltadeu6`
  - grupos: `terraria`, `mysql`, `networkmanager`, `wheel`, `storage`
  - shell `fish`
- virtualizacao:
  - `libvirtd.enable = true`
  - `docker = false`
  - `waydroid = true` (pacote `waydroid-nftables`)
  - `podman = true` (rootless)
- desktop infra:
  - fontes Nerd Fonts
  - `xdg.portal` com portal GTK
  - `allowUnfree = true`

### Notas importantes sobre `configuration.nix`

- `services.transmission` e `services.syncthing` foram removidos; nao reintroduza sem pedido explicito.
- Os segredos do Syncthing tambem foram removidos do repo.
- O servico `nix-flake-update` nao depende mais de path absoluto fixo do checkout; ele busca um repo sob `$HOME` contendo `hosts/Nixos/configuration.nix`.
- `nix-flake-update` faz:
  - `nix flake update --commit-lock-file`
  - `nixos-rebuild switch --flake "$repo_dir#Nixos"`
  - somente se o repo estiver limpo exceto por `flake.lock`

## Estrutura do Home Manager (`home/ltadeu6.nix`)

Este modulo concentra:

- identidade do usuario:
  - `home.username = "ltadeu6"`
  - `home.homeDirectory = "/home/ltadeu6"`
  - `home.stateVersion = "25.11"`
- programas/configs gerenciados:
  - `kitty`
  - `dunst`
  - `gtk`
  - cursor `Breeze`
  - `xdg.mimeApps`
  - `xdg.userDirs`
  - `spotifyd`
  - `programs.home-manager.enable = true`
- session variables:
  - `MANPAGER`
  - `HYPRCURSOR_THEME`
  - `HYPRCURSOR_SIZE`
  - `QT_QPA_PLATFORMTHEME`
- ativacao custom:
  - `home.activation.ociCredentials`
  - cria `~/.oci/` e symlinks `key.pem` e `config` para `/run/agenix/oci_key` e `/run/agenix/oci_config`
  - `home.activation.openclawGatewayEnv`
  - gera `~/.config/openclaw/gateway.env` a partir de `/run/agenix/openclaw_gateway_token`

### Arquivos publicados/gerados pelo Home Manager

- Hypr:
  - publica `configs/hypr/hyprland.conf`
  - publica `configs/hypr/nixos.png` (wallpaper do tema `dracula`)
  - gera `~/.config/hypr/scripts/screenshot-active-window.sh`
- Hyfetch:
  - gera `~/.config/hyfetch.json`
- Waybar:
  - publica `config` e `style.css` (o `style.css` importa as cores do tema atual)
  - publica `air_control.py`
  - publica `spotify_status.sh`
  - publica `launch.sh`
  - publica `switch_sink.sh`
- Doom:
  - publica `config.el`, `init.el`, `packages.el`
- Wofi:
  - publica `config`, `style.css`, `menu`, `menu.css`

### Dependencias de `home.packages`

Nao replique toda a lista daqui em outras docs; a fonte de verdade e `home/ltadeu6.nix`.

Pacotes de sessao e desktop usados diretamente pelos configs:

- `waybar`
- `hyprpaper`
- `wofi`
- `pavucontrol`
- `playerctl`
- `jq`
- `grim`
- `slurp`
- `wl-clipboard`
- `networkmanager`
- `ludusavi`
- `hyprpicker`
- `papirus-icon-theme`
- `mpv`
- `evince`
- `ripgrep`

Pacotes relevantes para trabalho/dev presentes no estado atual:

- `unstable.codex`
- `opencode` empacotado via Home Manager com `libstdc++.so.6` no `LD_LIBRARY_PATH`
- `unstable.vscode` (o `vscode` 1.144 do 26.05 falha no patchPhase; voltar quando corrigir)
- `clang-tools`
- `nodejs`
- `stylelint`
- `html-tidy`
- `shfmt`
- `shellcheck`
- `black`
- `isort`
- `pipenv`
- `nixfmt-classic`
- `fd`
- `tmux`
- `texlab`

Pacotes de uso geral e apps pesados presentes:

- `tor-browser`
- `libreoffice`
- `gimp`
- `inkscape`
- `blender`
- `discord-ptb`
- `android-studio`
- `gnome-boxes`
- `prismlauncher`
- `sageWithDoc`

Para lista completa, consulte diretamente `home.packages`.

## Arquivos e comportamento por aplicacao

### Hyprland

Arquivo principal:

- `configs/hypr/hyprland.conf`

Comportamentos importantes:

- Define dois monitores por descricao:
  - LG ultrawide em alta taxa de refresh
  - monitor lateral `STD Computer Inc LED`
- Autostart:
  - `noctalia`, como servico de usuario `noctalia.service` (`home/noctalia.nix`,
    `Restart=on-failure`): o `exec-once` importa
    `WAYLAND_DISPLAY`/`DISPLAY`/`HYPRLAND_INSTANCE_SIGNATURE`/`XDG_CURRENT_DESKTOP`
    para o systemd do usuario e da `systemctl --user restart noctalia.service`.
    O servico nao tem `Install`: o `graphical-session.target` nao e ativado
    nesta sessao, entao quem inicia e o Hyprland.
  - `apply-wallpaper` (gera o config do hyprpaper e o inicia)
  - `kdeconnectd` (sem o icone de bandeja; o Noctalia mostra o celular)
  - shell snippet que usa `hyprctl`, `jq` e `xrandr` para forcar monitor primario
- `antimicrox` e o perfil `/etc/antimicrox/controller-mouse.amgp` continuam instalados, mas nao iniciam automaticamente porque o perfil pode prender o cursor no centro da tela.
- Launcher:
  - usa `noctalia msg panel-toggle launcher`
- Gerenciador de arquivos: `$mainMod, N` abre o Luciole (segue a paleta do
  Noctalia; tambem e o seletor de arquivos do portal); `$mainMod SHIFT, N` abre o `yazi` num kitty (`programs.yazi`
  em `home/ltadeu6.nix`; integracao de shell do modulo desligada porque exige
  `programs.fish` do HM). O comando `y` (`~/.config/fish/functions/y.fish`)
  abre o yazi e entra no diretorio ao sair.
- Screenshots:
  - area via `grim` + `slurp`
  - tela inteira via `grim`
  - janela ativa via script gerado pelo Home Manager
- Workspaces:
  - workspaces `1..9` no monitor ultrawide; `1..5` persistentes, o `5` e dos agentes do `nc-tarefas`
  - workspace `10` no monitor lateral
- Regras especiais:
  - Steam e jogos Proton na workspace 4
  - Emacs na workspace 2
- Multimedia keys:
  - dependem de `playerctl`

Cuidados:

- O autostart assume disponibilidade de `kdeconnectd`, `hyprctl`, `jq` e `xrandr`.
- Se alterar nomes/descricoes de monitor, ajuste tanto os `monitor = ...` quanto o snippet que detecta a saida primaria.

### Hyprpaper

- O wallpaper vem do tema: cada tema publica `backgrounds/` e `thumbs/` em
  `~/.config/themes/<nome>/`, e o `apply-wallpaper` gera
  `$XDG_STATE_HOME/hyprpaper/hyprpaper.conf` apontando para o background
  escolhido, reiniciando o hyprpaper.
- O `dracula` usa `configs/hypr/nixos.png`; os demais vem de
  `home/wallpapers.nix`. Ver "Temas / theme switcher" para as armadilhas
  (extensao obrigatoria, webp no wofi, ausencia de IPC, `setsid --fork`).
- Para trocar o wallpaper do `dracula`, substitua `configs/hypr/nixos.png`.

### Noctalia

Substitui a waybar, o dunst e o wofi como launcher (2026-12). Fontes:
`home/noctalia.nix` e `configs/noctalia/`.

- `config.toml` e `plugins-locais/` sao links para o checkout: editar e rodar
  `noctalia msg config-reload`, sem rebuild. Paletas exigem rebuild.
- Roda como servico de usuario `noctalia`, iniciado pelo `exec-once` do Hyprland.
- O plugin `spotify-player` toca pelo Soloist, binario fora do store em
  `~/.local/share/soloist/` que vence em 90 dias (atualizar: ver
  `home/noctalia.nix`). A chave de API dele fica fora do repo.
- Para voltar a waybar: ver o cabecalho de `home/noctalia.nix`.

### Waybar (desligada)

Arquivos principais:

- `configs/waybar/config`
- `configs/waybar/style.css`
- `configs/waybar/air_control.py`
- `configs/waybar/launch.sh`
- `configs/waybar/switch_sink.sh`
- `configs/waybar/spotify_status.sh`

Modulos relevantes:

- `hyprland/workspaces`
- `cava`
- `custom/ac`
- `clock`
- `custom/spotify`
- `network`
- `bluetooth`
- `pulseaudio`
- `backlight`
- `battery`
- `custom/poweroff`

Dependencias e assumptions do Waybar:

- `custom/spotify` depende de `spotifyd` e `playerctl`.
- `pulseaudio` usa `pavucontrol` e `pactl`.
- `bluetooth` chama `bluetoothctl`.
- `custom/ac` executa `~/.config/waybar/air_control.py`.
- Os botoes de lock chamam `hyprlock`.
- O modulo `cava` aborta a waybar inteira (SIGABRT em `CavaBackend::freeBackend`)
  quando o PipeWire e reiniciado; por isso a waybar roda como servico com
  reinicio automatico e o PipeWire nao reinicia em switch (2026-10-09).
- Para reiniciar a waybar: `systemctl --user restart waybar`; para recarregar
  so o CSS: `systemctl --user reload waybar` (ou `pkill -SIGUSR2 waybar`).

Cuidados:

- `configs/waybar/config` referencia `hyprlock`, `bluetoothctl` e o modulo `cava`.
- Nem toda dependencia usada no runtime aparece perto do arquivo que a consome; verifique `home.packages`, `environment.systemPackages` e os servicos do sistema antes de alterar comandos.

### Temas / theme switcher

Arquivos principais:

- `home/palettes.nix` (gerado): 23 paletas no vocabulario do Omarchy
  (`accent`, `selection`, `muted`, quatro niveis de background e de
  foreground, as 13 cores). 22 vem de `omacom/omarchy`, branch `quattro`,
  `themes/<nome>/colors.toml`; `dracula` e o visual desta maquina escrito no
  mesmo vocabulario. Reimportar tema de la e copia, nao traducao.
- `home/themes.nix`: o mapa `roles` traduz esse vocabulario para os nomes que
  os configs dos apps usam, e os geradores por app produzem os arquivos.

Como funciona:

- O Nix gera **todos** os temas de uma vez no store e o Home Manager publica
  cada um em `~/.config/themes/<nome>/` com `waybar-colors.css`,
  `wofi-style.css`, `hypr-colors.conf`, `kitty-colors.conf`,
  `dunst-colors.conf`, `doom-omarchy-theme.el` e `mode`.
- Os apps nao leem o tema direto; leem `~/.config/current-theme`, um symlink.
  Trocar de tema e trocar o symlink e mandar reload: **nao precisa de rebuild**.
- `theme-switch [nome]` troca; sem argumento abre o **seletor visual**, com o
  `preview.png` de cada tema como miniatura e o ativo marcado.
  `theme-current` imprime o ativo e `theme-list` lista os 23 marcando o atual.
  Bind: `$mainMod SHIFT, T`.
- `wallpaper-switch [arquivo|--next]` troca o wallpaper **dentro do tema
  atual**; sem argumento abre o seletor visual com os backgrounds do tema.
  A escolha e lembrada por tema em `$XDG_STATE_HOME/theme-wallpaper/<tema>`,
  entao voltar a um tema recupera o wallpaper que estava nele.
  Binds: `$mainMod SHIFT, W` (seletor) e `$mainMod CTRL, W` (proximo).
- `apply-wallpaper` aplica o wallpaper do tema atual: gera
  `$XDG_STATE_HOME/hyprpaper/hyprpaper.conf` e reinicia o hyprpaper. E o
  unico lugar que decide qual arquivo entra -- `theme-switch`, o
  `wallpaper-switch` e o `exec-once` do Hyprland todos passam por ele.

Como cada app recebe o tema:

| App | Mecanismo | Reload |
|-----|-----------|--------|
| waybar | `@import` **relativo** em `configs/waybar/style.css` | `SIGUSR2` |
| wofi | `@import` **absoluto** no `~/.config/wofi/style.css` gerado | relê ao abrir |
| kitty | `include` absoluto via `programs.kitty.extraConfig` | `SIGUSR1` |
| fish | `~/.config/fish/conf.d/theme.fish` faz `source` de `current-theme/fish-colors.fish` | `set -U __theme_serial` dispara handler em todas as sessoes |
| starship | `~/.config/starship.toml` symlink fora do store | relê a cada prompt |
| yazi | `~/.config/yazi/theme.toml` symlink fora do store | relê ao abrir |
| Hyprland | `source` absoluto em `configs/hypr/hyprland.conf` | `hyprctl reload` |
| dunst | drop-in `~/.config/dunst/dunstrc.d/50-theme.conf` (symlink fora do store) | `dunstctl reload` |
| Doom Emacs | `custom-theme-load-path` aponta para o tema atual; simbolo fixo `doom-omarchy` | `emacsclient` + `load-theme` |
| GTK | `dconf write` de `color-scheme` conforme o `mode` do tema | imediato (so GTK4/libadwaita) |
| GTK4/libadwaita (Nautilus etc.) | `gtk.gtk4.extraCss` importa por caminho absoluto `current-theme/gtk4.css`, que redefine as variaveis CSS do libadwaita (`--window-bg-color`...) | ao reabrir o app |
| wallpaper | `apply-wallpaper` gera o `hyprpaper.conf` em runtime | reinicia o hyprpaper |

Cuidados:

- **Caminho relativo vs absoluto nao e estilo, e obrigacao.** O `source` do
  Hyprland trata o valor como glob e nao expande `~`. O wofi carrega CSS com
  `load_from_data`, entao `@import` relativo resolve contra o diretorio de
  trabalho do processo. A waybar usa `load_from_path` e e o unico caso em que
  o relativo esta correto. Os tres falham em silencio quando errados.
- `~/.config/current-theme` e estado de runtime e **nao** e gerenciado pelo
  Home Manager de proposito; se fosse, o switch desfaria a troca. Criado
  apontando para `dracula` pelo `home.activation.currentThemeDefault` apenas
  quando nao existe.
- Nao redeclare `col.active_border` / `col.inactive_border` em
  `configs/hypr/hyprland.conf`: o `source` do tema vem depois do bloco
  `general {}` e a redeclaracao esconderia a troca.
- O tema Doom e **gerado** por `def-doom-theme` a partir da paleta, nao
  mapeado para os temas prontos do `doom-themes` (que nao tem catppuccin,
  everforest nem kanagawa). Nao ha bloco de faces extra: a sintaxe
  `&override` falha nesta versao com `wrong-type-argument listp &override`,
  e o `doom-themes-base` deriva as faces da paleta.
- Ao adicionar cor nova a um app, acrescente ao mapa `roles` -- nao espalhe
  hex pelos configs.
- Wallpaper: cada tema publica `backgrounds/` (arquivos originais do Omarchy,
  nomes preservados -- a numeracao define a ordem e o primeiro e o default) e
  `thumbs/<arquivo>.png`. O `dracula` tem so `configs/hypr/nixos.png`.
- **O wofi nao renderiza webp.** Verificado na tela: no seletor os `.jpg`
  apareciam e os `.webp` ficavam sem imagem, e a maioria dos backgrounds do
  Omarchy e webp. Por isso existe `thumbs/`, com PNG 320x180 gerado por
  imagemagick; o wallpaper aplicado continua sendo o arquivo original, que o
  hyprpaper le sem problema.
- O `hyprpaper.conf` **nao** fica no store: qual background esta escolhido e
  decisao de runtime. O hyprpaper 0.8.4 escolhe o decoder pela extensao do
  arquivo e nao tem request de IPC para trocar wallpaper
  (`hyprctl hyprpaper ...` responde sempre "invalid hyprpaper request"), por
  isso a troca e por reinicio do processo.
- Ao montar o diretorio do tema em `mkTheme`, o argumento do `linkFarm`
  precisa de **parenteses**: aplicacao de funcao liga mais forte que `//`,
  entao `linkFarm "x" { ... } // extra` passa so o primeiro attrset e mescla
  o resto no resultado. O Nix aceita (`//` sobre derivation e valido) e o
  build passa, mas o tema sai sem os arquivos extras.
- Ao (re)iniciar o hyprpaper em script de ativacao ou no switcher, use
  `setsid --fork`. Com `&` o processo morre junto com o script e a sessao
  fica **sem wallpaper nenhum**; e nao condicione o start a ele "ja estar
  rodando", senao um hyprpaper morto nunca volta.
- O fish 4.3 criou `~/.config/fish/conf.d/fish_frozen_theme.fish` com cores
  fixas do Dracula; ele continua la, mas o `theme.fish` vem depois na ordem
  alfabetica e ganha. Nao use `fish_config theme save`: grava hex fixo de novo.
- Starship: `scan_timeout = 200` no `starship.toml` gerado; com o default de
  30 ms o scan de `~` estourava e o prompt avisava timeout ao abrir o shell.
- Fora do sistema de temas hoje: apps GTK3 (leem `settings.ini` estatico) e
  os dashboards do Home Assistant.

### Perifericos configuraveis (mouse e teclado MIDI)

- Mouse Logitech G300s (`046d:c246`): `services.ratbagd.enable` +
  `piper` (GUI) / `ratbagctl` (CLI), driver `logitech_g300` do libratbag.
  Grava DPI, botoes e LED nos perfis da memoria do mouse; substitui o ratslap.
- Arturia Minilab3 (`1c75:220b`): `sysex-controls` (editor GTK4 livre que
  substitui o MIDI Control Center), empacotado em `pkgs/sysex-controls.nix`
  porque nao existe no nixpkgs. Fala SysEx pelo sequencer ALSA, entao funciona
  com o FluidSynth conectado. Atualizacao de firmware continua exigindo o
  software da Arturia (VM Windows).

### Waybar AC / Home Assistant

Arquivo principal:

- `configs/waybar/air_control.py`

Regras atuais:

- Usa apenas stdlib Python:
  - `urllib`
  - `json`
  - `fcntl`
  - etc.
- Nao depende de `requests`, apesar de `python3Packages.requests` existir em `home.packages`.
- Fala com Home Assistant em `http://localhost:8123`.
- Controla a entidade `climate.ar`.
- Le token em `~/.config/secrets/ha_token`.
- Usa debounce e estado local em `~/.cache`.
- Arquivos de cache:
  - `~/.cache/waybar_air_state.json`
  - `~/.cache/waybar_air_state.lock`
- Regras de UX:
  - alteracoes de setpoint/modo/fan aparecem primeiro na UI
  - envio real e atrasado por debounce
  - `fan_only` e `dry` mostram temperatura atual do ambiente
  - fan speed aparece como indicador pequeno/subscrito

### Spotify no Waybar

Arquivo principal:

- `configs/waybar/spotify_status.sh`

Regras atuais:

- Descobre o player com `playerctl -l | rg '^spotifyd\.instance'`.
- Mostra artista + titulo.
- Usa um icone para `Playing` e outro para `Paused`.
- So faz sentido se `services.spotifyd.enable = true`, o que esta habilitado hoje em `home/ltadeu6.nix`.

### Doom Emacs

Arquivos principais:

- `configs/doom/init.el`
- `configs/doom/config.el`
- `configs/doom/packages.el`

Estado atual:

- `init.el` habilita uma lista longa de modulos Doom, incluindo:
  - `vertico`
  - `corfu`
  - `treemacs`
  - `vterm`
  - `lsp`
  - linguagens como `cc`, `ess`, `gdscript`, `json`, `java`, `javascript`, `kotlin`, `latex`, `nix`, `org`, `python`, `qt`, `rust`, `sh`, `web`, `yaml`
- `packages.el` adiciona:
  - `org-ref`
  - `vue-mode`
  - `kivy-mode`
  - `treemacs-all-the-icons`
- `config.el` contem:
  - identidade do usuario
  - `custom-theme-load-path` apontando para o tema ativo do sistema
  - fontes FiraCode Nerd Font Mono
  - ajustes de LSP/clangd
  - integracao com `org-ref`
  - configuracao de PDF tools
  - classe `abntex2` para LaTeX
  - dashboard customizado

Cuidados:

- Se alterar modulos ou `packages.el`, normalmente e preciso rodar `doom sync` fora do fluxo Nix.
- Nao documente `config.org` ou `custom.el` como fonte de verdade; esses arquivos nao sao parte ativa do repo atual.

### Wofi

Arquivos principais:

- `configs/wofi/config`
- `configs/wofi/style.css.in`
- `configs/wofi/menu`
- `configs/wofi/menu.css`

Estado atual:

- `config` define um launcher `drun` centralizado com prompt `Buscar...`.
- `menu` parece ser config auxiliar para `wofi-wifi-menu`, que **nao esta
  instalado** hoje.
- `style.css.in` e template: as cores vem da paleta do tema ativo.
- `menu.css` importa o `style.css` publicado por caminho absoluto, pelo mesmo
  motivo de `load_from_data` descrito em "Temas / theme switcher".

### OpenClaw

Arquivo principal:

- `home/openclaw.nix`

Estado atual:

- O modulo esta presente, mas desligado pelo gate `enableOpenClaw = false` em `flake.nix`.
- Quando habilitado, ele:
  - liga `programs.openclaw`
  - usa `../openclaw/documents`
  - configura gateway local
  - busca token em `OPENCLAW_GATEWAY_TOKEN`
  - aponta o provider Ollama para `http://127.0.0.1:11434`
  - usa modelo `ollama/gemma4:e4b`

### Backups locais de saves de jogos

Fonte principal:

- `home/ltadeu6.nix`

Estado atual:

- O Home Manager instala `ludusavi`.
- O timer de usuario `game-save-ludusavi-backup.timer` roda de hora em hora.
- O servico `game-save-ludusavi-backup.service` executa Ludusavi em modo CLI.
- Os backups locais ficam em `~/Backups/game-saves/ludusavi`.
- O formato usado e `simple`, com retencao de 14 backups completos e 14 diferenciais por jogo.
- Para jogos do Lutris no prefix `~/Games/none`, o servico tambem cria snapshots locais de `~/Games/none/drive_c/users/steamuser`.
- Esses snapshots ficam em `~/Backups/game-saves/lutris-wine-userdata/snapshots`, com `latest` apontando para o snapshot mais recente.
- Os snapshots do Lutris usam hardlinks via `rsync --link-dest` e mantem os 14 mais recentes.

Cuidados:

- Este fluxo e apenas local; nao ha Restic, OCI ou outro destino remoto para saves de jogos no estado atual.
- Se adicionar backup remoto depois, mantenha segredos fora do repo e prefira um repo separado dos backups do VPS.
- Nao faca backup bruto de `~/.local/share/Steam/steamapps`; prefira Ludusavi e excecoes pontuais para jogos nao detectados.
- Nao use `--wine-prefix ~/Games/none` em uma varredura geral do Ludusavi sem nomes de jogos; isso gera muitos falsos positivos por causa dos arquivos de registro do prefix.
- Se adicionar jogos novos ao Lutris usando o mesmo prefix `~/Games/none`, eles entram automaticamente no snapshot local do Lutris, mesmo que o Ludusavi nao conheca o jogo.

### Agentes pessoais (`agente`)

Fontes: `home/agentes.nix` (lista, nomes, areas, workspace), `configs/agentes/`.

- Quatro conversas fixas do Claude: `pc`, `apps`, `jogos`, `assistente`. O usuario
  escolhe com quem falar (menu `agente`, `agente pc`, ou o app do Claude, onde
  aparecem no grupo "Pessoal"). As tarefas do trabalho seguem no `nc-tarefas`.
- Cada uma roda num servico `agente-<id>`, em `tmux -L agente-<id>`, sem prefixo nem
  barra. Fechar a janela nao encerra; se o Claude sair, a mesma conversa reabre.
- Grupos no app do Claude (2026-12-24): o app agrupa pelo repositorio do GitHub da pasta
  e mostra o ramo embaixo do nome. Por isso cada agente roda em `~/Agentes/<id>`, um git
  vazio com origem `ltadeu6/Pessoal` (nao existe no GitHub). O push e barrado por gancho
  `pre-push`: com `remote.origin.pushurl` definido o app nao agrupa. As tarefas NC e
  o `claude-rc` ficam no git de `~/Tarefas`, com origem `ltadeu6/Trabalho`. O Claude pergunta
  "Trust this folder?" uma vez por repositorio git: nao crie um git por tarefa, senao cada
  uma trava nessa pergunta. O grupo e fixado quando a conversa nasce: para
  mudar uma antiga, so com copia, que vira outra entrada no app:
  `touch ~/.local/state/agentes/<id>.copiar` e reiniciar o servico.
  A `memory` dos quatro e um link para a de `~`. Nao apague `~/Agentes`.
- Id da conversa em `~/.local/state/agentes/<id>`. O `/clear` troca o id: um gancho
  SessionStart grava o novo. Para apontar para outra conversa de `~`, edite o arquivo
  e reinicie o servico (ela continua numa copia). Se ela ja estiver aberta em outra janela, o servico espera.
- O Hyprland abre as janelas no workspace 1 com `agente janelas` (so as que faltam).
- Rebuild nao reinicia os servicos (`X-SwitchMethod = keep-old`), para nao derrubar
  conversa: mudancas valem no proximo boot ou `systemctl --user restart agente-<id>`.

### Central do celular (`central-pc`)

Fontes: `home/central.nix`, `configs/central/` (`central.py` som, musica e energia;
`compartilhar.py`; `caixa.py` PC -> celular; `terminal.py` e `tmux.conf`). O app fica em
`~/Projetos/Android/AcordarPC` (Central, `com.ltadeu6.acordar`).

- Servico de usuario em `http://100.64.0.0:19780`, HTTP dentro do Tailscale. Como o
  firewall esta desligado, ele escuta so no endereco do Tailscale, recusa cliente fora
  de `100.64.0.0/10` e exige a senha em toda chamada. Nao troque para `0.0.0.0`.
- Senha em `~/.config/secrets/central_pc` (nao e agenix), criada no primeiro uso;
  `central-pc senha` mostra. Para trocar: apague o arquivo e reinicie o servico.
- `GET /estado` (som e musica), `GET /energia` (motivos para nao desligar),
  `POST /som`, `/musica`, `/desligar`.
- Desligar responde 409 com os motivos (agente fora de `idle` em `~/.claude/sessions`,
  VM aberta em `qemu:///session`) ate o app devolve-los em `ciente`. Nao desliga a VM
  antes: quem confirma por cima do aviso corta a VM.
- Ligar nao passa por aqui: e o dongle por MQTT. Nao ha suspender (NVIDIA).
- Musica: Spotify pelo servico local do plugin spotify-player (porta 19731); o resto,
  por `playerctl`.
- Compartilhar (menu do Android, "Enviar ao PC"): `/link` abre no navegador (so http e
  https), `/texto` vai para a area de transferencia, `/arquivo` para Downloads sem
  sobrescrever nada.
- Do PC para o celular: `central-pc enviar` (arquivos, link ou texto; sem nada, o texto
  copiado). Fica em `~/.local/state/central-pc/caixa` ate o app buscar; o PC so toca uma
  porta que o app escuta, e insiste a cada minuto por ate 7 dias.
- Terminal: a senha nao basta. O celular tem uma chave que so assina com a digital, e o PC
  so aceita a que foi liberada com `central-pc autorizar` (conferir o codigo). `central-pc
  esquecer` tira o acesso de todos. Chaves em `~/.local/state/central-pc/`.
- O terminal e um `tmux -L central` num scope proprio: sobrevive ao app fechado e ao
  reinicio do servico. `central-pc terminal` abre a mesma sessao no PC. Cada aba do app e
  uma janela desse tmux; no PC, sem barra, `tmux next-window` troca.
- Testar sem afetar o servico: `CENTRAL_PORTA`, `CENTRAL_SENHA`, `CENTRAL_ESTADO`,
  `CENTRAL_TMUX`, `CENTRAL_DOWNLOADS` e `CENTRAL_DESLIGAR="touch /tmp/x"`. O app debug
  aponta para a porta 19781.

### Tarefas do Nextcloud (`nc-tarefas`)

Fontes: `home/nc-tarefas.nix`, `configs/nc-tarefas/nc-tarefa.py`,
`configs/nc-tarefas/instrucoes-agente.md`.

- O usuario manda tarefas subindo arquivos no Nextcloud do NixOracle (em geral um
  `TODO.zip` com `TODO.txt` + planilhas). O servico de usuario `nc-tarefas`
  (`nc-tarefa vigiar`) lista `/var/lib/nextcloud/data/ltadeu6/files` por
  `ssh root@tadix.dev` a cada 60 s.
- Deteccao por **(inode, tamanho, mtime)** contra o ultimo estado visto. Nao
  basta comparar mtime ("mais novo que"): o Nextcloud preserva o mtime do cliente,
  e arquivo enviado com data antiga ja passou despercebido antes; mas todo upload
  grava arquivo novo, com inode novo. **Nao use ctime**: um `chown -R` de agente
  mudou o ctime de tudo e reabriu uma tarefa ja feita (2026-11-04). Um lote so
  vira tarefa quando fica igual por dois ciclos (upload terminado).
- Cada lote vira `~/Tarefas/NC/<data>_<hora>-<nome>/` (`entrada/`, `MANIFESTO.md`,
  `TAREFA.md`, `run.sh`, `tarefa.json`). Triagem com `claude -p` (sonnet, so
  leitura): `tarefa`/`duvida` abre `claude --dangerously-skip-permissions
  --remote-control` num kitty no workspace 5 (`hyprctl -i 0 dispatch exec`);
  `nao` so notifica.
- Sem Hyprland (2026-12-20): se o `hyprctl` falhar, nao existir ou passar de 15 s,
  o `run.sh` abre numa janela do `tmux -L nc-tarefas` (sessao `nc`, janela com o id
  da tarefa; `tmux -L nc-tarefas attach -t nc`). A sessao e criada com
  `systemd-run --user --scope --collect --unit nc-tarefas-tmux-<aleatorio>`, fora do
  cgroup do servico, para reiniciar o `nc-tarefas` nao matar os agentes; se ja
  existe, `new-window -d`. So se o tmux tambem falhar a tarefa fica `lancar` e e
  reaberta no proximo ciclo. A notificacao diz onde o agente abriu.
- Ligar o PC sozinho (2026-12-24): o `nc-tarefa` publica a lista de vistos em
  `/var/lib/acordar-pc/vistos.json` no NixOracle (so quando muda). La, o servico
  `acordar-pc` (`hosts/NixOracle/acordar-pc.nix`, `configs/nc-tarefas/acordar-pc.py`)
  compara a cada 60 s com `files/`, usando `ignorado()` do proprio `nc-tarefa.py`.
  Novidade igual por dois ciclos + dongle `online` + `pc_ligado` = `OFF` → `PRESS` em
  `wol-dongle/button/ligar_pc/command`. No maximo 3 pedidos por lote, um a cada 5 min.
  Mudou `ignorado()`, `chave()` ou `VERSAO`? Precisa de deploy tambem no NixOracle.
- Servico `claude-rc` (2026-12-20): `claude remote-control --spawn same-dir` em
  `~/Tarefas`, dentro de `tmux -L claude-rc` (sessao `rc`), para abrir sessoes
  novas pelo celular/claude.ai. O script `claude-rc-servidor` reabre o servidor 30 s
  depois que ele sai (ele sai sozinho apos ~10 min sem rede). Na primeira vez e
  preciso `tmux -L claude-rc attach` e responder `y` a "Enable Remote Control?" e
  "Trust ~/Tarefas?".
- O usuario `ltadeu6` tem `linger = true` (`hosts/Nixos/configuration.nix`): os
  servicos de usuario `nc-tarefas` e `claude-rc` sobem no boot sem login.
- Encaminhamento (2026-12-02): a triagem tambem escolhe o destino. Se a tarefa
  continua a entrega de um agente anterior, ou o texto pede esse agente, ela vai
  para a mesma conversa: aberta, por mensagem (`claude -p` so com `SendMessage`);
  fechada, com `claude --resume`. Senao abre agente novo. `tarefa.json` guarda
  `sessao` (id da conversa) e `agente` (id da tarefa que abriu o agente, quando foi
  repassada). Sessoes abertas vem de `~/.claude/sessions/*.json` (formato interno do
  Claude Code, pode mudar). `nc-tarefa agentes` mostra o quadro.
- Repasse (2026-12-02): o agente que recebeu por engano roda `nc-tarefa repassar ID
  DESTINO "motivo"` antes de alterar algo. So quem esta com a tarefa pode (ou
  `--forcar`, a pedido do usuario), no maximo 2 vezes e nunca de volta. Os repasses
  ficam em `tarefa.json` e entram no prompt da triagem como erros anteriores.
- A VM Windows tem reserva entre sessoes: `~/.claude/skills/windows-vm/bin/uso_vm.py`
  (fora deste repo), usada por `winvm` e `cq`. Ver a skill `windows-vm`.
- O agente nao pergunta no chat: em ultimo caso usa `nc-tarefa perguntar`, que
  grava em `Claude/Perguntas/` no NC e espera a resposta (arquivo editado ou
  `<id> - resposta.txt`). `Claude/` e ignorado pelo vigia.
- **Escritas de agentes no NC precisam ser marcadas** (`cq publicar` ja faz;
  `nc-tarefa entregar`, ou `nc-tarefa visto CAMINHO`), senao viram tarefa nova.
- Estado: `~/.local/state/nc-tarefas/estado.json`. `nc-tarefa estado` lista
  pendencias e tarefas; `nc-tarefa iniciar [--desde "AAAA-MM-DD HH:MM"]`
  (hora local; o servidor mostra UTC) refaz a linha de base.
- O servico depende da chave ssh sem senha para `root@tadix.dev` e do
  `claude` logado do usuario.

### TF2 / mira travada (SDL3 + Xwayland) -- resolvido upstream

- Causa (apurada em 2026-10-03; SDL upstream #16163): o SDL 3.4.14 do Steam
  Linux Runtime `sniper` guardava em cache o modo dos eixos do ponteiro mestre
  do XInput2; sob o Xwayland o mestre alterna entre absoluto e relativo, e o
  mouse em velocidade constante virava giro zero. Nao era Hyprland nem config.
- De 2026-10-03 a 2026-11-01 havia o modulo `home/tf2-sdl-fix.nix`, que
  instalava um `libSDL3.so.0` corrigido (1 byte) carregado via
  `SDL3_DYNAMIC_API`. Foi removido em 2026-11-01: o `sniper`
  `3.0.20261021` traz `SDL-release-3.4.18`, que contem a correcao (PR #16267),
  e a Valve tirou do ar o `.deb` 3.4.14 que o modulo baixava (404 quebrava o
  rebuild).
- A opcao de lancamento do TF2 no Steam (`localconfig.vdf`, fora do Nix) deve
  ficar sem o `SDL3_DYNAMIC_API=...`:
  `ENABLE_VKBASALT=1 gamemoderun %command% -novid -nosteamcontroller -nohltv -fullscreen`.
  Mesmo se ficar, o dynapi recusa o override antigo (tabela de API menor) e
  usa o SDL do runtime.
- Se a mira voltar a travar: conferir a versao com
  `strings <sniper>/files/lib/x86_64-linux-gnu/libSDL3.so.0.* | grep SDL-release`
  e o historico do git deste modulo. Contorno oficial da Valve:
  `STEAM_COMPAT_RUNTIME_SDL2=classic %command%`.

### TF2 / cfgs e binds

Fontes de verdade:

- `configs/tf2/overrides/*.cfg` -> `tf/cfg/overrides/`
- `configs/tf2/comfig-custom/` -> `tf/custom/comfig-custom/` (preset `ultra` e
  addons null-canceling-movement, flat-mouse e no-tutorial)
- `home/tf2-cfg.nix`: fixa a versao do mastercomfig (`comfigVersion`, hoje
  9.100.1) e os hashes dos `.vpk` (base + 3 addons), baixados das releases do
  GitHub; a ativacao copia tudo para
  `/mnt/games/SteamLibrary/steamapps/common/Team Fortress 2/tf/`.

Como funciona:

- O mastercomfig executa `overrides/autoexec.cfg` e `overrides/modules.cfg` no
  inicio, e a cada troca de classe `overrides/game_overrides.cfg` seguido de
  `overrides/<classe>.cfg`.
- `game_overrides.cfg` devolve MOUSE3/4/5 ao padrao em toda troca de classe,
  para nenhum bind vazar entre classes; cada `<classe>.cfg` so redefine o que
  precisa.
- Binds atuais: engineer (M3/M4/M5 destroem e reconstroem sentry, dispenser e
  entrada do teleporte), medic (M4 troca resistencia do Vaccinator, M5 estoura
  o uber), spy (M3 ultimo disfarce, M4 medic, M5 scout), pyro (airblast e troca
  para slot2/slot3 ao soltar, sem `wait`).
- `autoexec.cfg` mantem `con_logfile "console.log"`, de que o servico
  `tf2-crashwatch` depende.

Cuidados:

- Sao copias reais, nao symlinks: o TF2 le os cfgs de dentro do container do
  pressure-vessel, que nao monta `/nix/store`.
- Edicoes feitas direto na pasta do jogo sao sobrescritas no proximo rebuild;
  edite em `configs/tf2/overrides/`.
- Se `/mnt/games` nao estiver montado, a ativacao nao faz nada.
- Arquivos nessa pasta que nao estao no repo (ex.: `autoexec.cfg.bak`, os
  `.sound.cache` e outros mods em `tf/custom`) nao sao tocados nem removidos.
- Atualizar o mastercomfig: trocar `comfigVersion` e os 4 hashes
  (`nix-prefetch-url --type sha256 <url>`, converter com
  `nix hash convert --hash-algo sha256 --to sri`). Ao adicionar ou remover um
  addon, mexer nos dois lugares: a lista de `.vpk` em `home/tf2-cfg.nix` e o
  `addons.cfg`. Um `.vpk` removido do repo nao e apagado do jogo; apague a mao.

## Secrets e variaveis de ambiente

### Segredos versionados hoje

- `secrets/openai_api_key.age`
- `secrets/openclaw_gateway_token.age`
- `secrets/forgejo_api_token.age`
- `secrets/android_release_keystore.age`
- `secrets/android_release_store_password.age`
- `secrets/android_release_key_password.age`
- `secrets/matrix_android_firebase_service_account.age`
- `secrets/matrix_android_google_services.age`
- `secrets/matrix_android_commander_credentials.age`
- `secrets/cloudflare_worker_api_token.age`
- `secrets/cloudflare_dns_api_token.age`
- `secrets/minecraft_rcon_password.age`
- `secrets/wireguard_private_key.age`
- `secrets/oci_key.age`
- `secrets/oci_config.age`

### Regras do agenix

- Fonte de verdade: `secrets/secrets.nix`
- Nunca grave segredo em texto puro no repo.
- Se adicionar novo `.age`, atualize `secrets/secrets.nix` e o consumo correspondente no modulo Nix.

### Exposicao em runtime

- `fish.shellInit` exporta:
  - `OPENAI_API_KEY`
  - `OPENCLAW_GATEWAY_TOKEN`
  - `FORGEJO_API_TOKEN`
- `/etc/profile.d/openai.sh`, `/etc/profile.d/openclaw.sh` e `/etc/profile.d/forgejo.sh` fazem o mesmo para shells de login.
- O token do Home Assistant do Waybar AC NAO esta sob agenix neste repo; ele e lido diretamente de `~/.config/secrets/ha_token`.

### Android signing

- A chave de assinatura Android para distribuicao fora da Play Store fica em `secrets/android_release_keystore.age`.
- As senhas ficam em `secrets/android_release_store_password.age` e `secrets/android_release_key_password.age`.
- O alias padrao da chave e `release`.
- O helper `android-signing-env` exporta `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_TYPE`, `ANDROID_KEY_ALIAS`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD` e `PUSH_GATEWAY_URL` apenas para o comando filho.
- `PUSH_GATEWAY_URL` aponta para `https://matrix-push-gateway.ltadeu6.workers.dev`.
- Use `android-signing-env ./gradlew assembleRelease` ou `android-signing-env ./gradlew bundleRelease`; nao exporte essas senhas globalmente.
- Secrets locais do projeto `matrix-android` tambem ficam sob agenix:
  - `matrix_android_firebase_service_account` materializa `.secrets/firebase-service-account.json`.
  - `matrix_android_google_services` materializa `app/google-services.json`.
  - `matrix_android_commander_credentials` materializa `.mc/credentials.json`.
- O helper `matrix-android-secrets [project-dir]` cria symlinks desses tres arquivos para `/run/agenix`; por default usa o diretorio atual.
- Nao migre `local.properties`, debug keystores, `.gradle`, `.wrangler` ou caches locais do `matrix-android` para este repo sem um motivo explicito.

### Cloudflare

- `secrets/cloudflare_worker_api_token.age` contem um token para deploy de Workers no account local.
- `secrets/cloudflare_dns_api_token.age` contem um token para DNS/Zone Read.
- `cloudflare-worker-env <comando>` exporta `CLOUDFLARE_API_TOKEN` apenas para o comando filho usando o token de Workers.
- `cloudflare-dns-env <comando>` exporta `CLOUDFLARE_API_TOKEN` apenas para o comando filho usando o token de DNS.
- O token bootstrap usado para criar outros tokens foi temporario; nao reintroduza `cloudflare_bootstrap_api_token.age` no repo. Se outro bootstrap for criado, use apenas para emitir tokens menores, revogue em seguida e remova o `.age` local.

## Dependencias implicitas e pontos de atencao

Itens que um agente deve verificar antes de mexer:

- `hyprlock` e chamado pelo Waybar, mas nao aparece explicitamente perto do modulo que o consome.
- `xrandr` e chamado por `configs/hypr/hyprland.conf`; confirme disponibilidade antes de trocar esse fluxo.
- `kdeconnectd` e usado no autostart do Hyprland.
- `bluetoothctl` e usado por Waybar.
- `playerctl` e usado tanto no Hyprland quanto no Waybar.
- `pactl` e necessario para `configs/waybar/switch_sink.sh`.
- `Home Assistant` local e `~/.config/secrets/ha_token` sao dependencias externas do controle de ar.
- `open-webui` depende do `ollama` configurado no host.
- `OLLAMA_CONTEXT_LENGTH` esta em `64000`; reduzir para 8k quebra prompts grandes de agentes com schemas de ferramentas.

### Home Assistant / Codex status

Arquivo principal:

- `configs/home-assistant/codex_status.py`

Estado atual:

- O host exporta preferencialmente o status web do Codex/ChatGPT a partir da sessao autenticada do navegador em `~/.zen/.../cookies.sqlite`, usando o container pessoal (`userContextId=1`) para buscar `/api/auth/session` e `/backend-api/wham/usage`.
- Se a sessao web nao estiver disponivel, o exporter faz fallback para `~/.codex/sessions/.../*.jsonl`.
- O export e feito pelo timer `codex-status-export`, que gera `/var/lib/hass/codex_status.json`.
- O Home Assistant le esse JSON via sensores `command_line`.
- Sensores expostos hoje:
  - `sensor.codex_5h_left`
  - `sensor.codex_5h_reset`
  - `sensor.codex_5h_reset_formatted`
  - `sensor.codex_weekly_left`
  - `sensor.codex_weekly_reset`
  - `sensor.codex_weekly_reset_formatted`

Cuidados:

- Nao tente obter esses dados via API de billing da OpenAI sem necessidade; o estado atual usa a sessao web do ChatGPT/Codex e mantem fallback local.
- Se mudar de perfil/container no Zen, ajuste `CHATGPT_COOKIE_DB` ou `CHATGPT_COOKIE_CONTEXT_PREFIX` no exporter antes de assumir que a coleta web continuara funcionando.
- Se mover a origem dos logs do Codex, ajuste `CODEX_SESSION_ROOT` no servico `codex-status-export`.
- O dashboard do Home Assistant continua em storage mode; a fonte declarativa aqui cobre os sensores, nao os cards da UI.

### Home Assistant / secagem de roupas

Fonte principal:

- `services.home-assistant.config` em `hosts/Nixos/configuration.nix`

Estado atual:

- O helper `input_boolean.secar_roupas` e declarado pelo repo.
- A automacao `secar_roupas_start` inicia o script ao ligar o helper.
- A automacao `secar_roupas_stop` desliga `climate.ar` ao desligar o helper.
- O script `script.secar_roupas_com_ar_condicionado` usa `climate.ar`.
- A dashboard `ui-lovelace.yaml` exibe um botao para alternar `input_boolean.secar_roupas`.
- A temperatura vem de `state_attr('climate.ar', 'current_temperature')`; nao ha sensor de umidade dedicado.
- A estrategia alterna aquecimento moderado para evaporar agua das roupas e `cool`/`dry` para condensar e drenar a umidade.
- No inicio, se a sala estiver abaixo de 24 C, o script usa `heat` com setpoint 25 C ate chegar em 25 C, segura ate 5 minutos se ainda estiver abaixo de 27 C, e tem timeout maximo de 15 minutos.
- Durante o loop, abaixo de 21 C o script usa `heat` com setpoint 24 C ate chegar em 24 C, segura ate 5 minutos se ainda estiver abaixo de 26 C, e tem timeout maximo de 20 minutos.
- Entre 23 C e 28 C, o script usa pulsos planejados de `cool` com setpoint 22 C por ate 15 minutos, depois volta para `dry` por ate 40 minutos.
- Acima de 28 C, o script nunca aquece; usa `cool` com setpoint 23 C por ate 20 minutos e depois `dry`.
- O tempo maximo de execucao e 6 horas; ao expirar, o script desliga `climate.ar` e desliga `input_boolean.secar_roupas`.
- Fan mode e definido apenas se o valor existir em `state_attr('climate.ar', 'fan_modes')`; a integracao atual aceita niveis numericos `1..5`.
- O script usa fan `3` no `dry`, fan `4` no `cool` e fan `5` no `heat`, sempre com fallback para um nivel abaixo.
- Apos trocar `hvac_mode`, o script espera 10 segundos antes de setpoint/fan para evitar comandos rejeitados durante `POWER_ON`.

Cuidados:

- Se trocar a entidade do ar, atualize `haAirConditioner` no `let` de `hosts/Nixos/configuration.nix`.
- Se trocar o helper, atualize `haLaundryDryingToggle` no mesmo `let`.
- Nao mova essa logica para arquivos em `/var/lib/hass` ou pela UI sem refletir a mudanca no repo.

### Home Assistant / dashboard do Codex

Arquivo principal:

- `configs/home-assistant/ui-lovelace.yaml`

Estado atual:

- A dashboard principal `Home` e declarativa e vem de `ui-lovelace.yaml`.
  No nixpkgs 26.05 o `lovelaceConfigFile` nao vira mais a dashboard default:
  ele cria a dashboard `nixos-lovelace` (URL `/nixos-lovelace`), cujo titulo e
  icone sao sobrescritos em `services.home-assistant.config.lovelace.dashboards`.
- A dashboard default `lovelace` ("Visao geral") ficou em storage mode com uma
  copia antiga, sem o botao de secar roupas; nao e gerenciada pelo repo. Para
  usar a `Home` como inicial, defina-a como padrao na UI e oculte a outra.
- A antiga dashboard extra `Visão Geral` (`ui-overview.yaml`) era copia identica
  da `Home` e foi removida; nao reintroduza.
- Os recursos custom do Lovelace sao declarados em `services.home-assistant.config.lovelace.resources`.
- O painel do Codex existe na dashboard principal `Home`.
- O painel escolhido para o Codex e o minimalista.

Dependencias visuais atuais:

- `lovelace-mushroom`
- `button-card`

Cuidados:

- Se algum desses recursos nao estiver instalado no HACS, a dashboard pode abrir com erro de `custom element doesn't exist`.
- Mudancas pela UI na dashboard principal nao sao a fonte de verdade; o repo sobrescreve `ui-lovelace.yaml`.
- Recursos Lovelace relevantes devem ser mantidos na configuracao declarativa, nao apenas pela UI.

## Arquivos gerados que NAO devem ser editados diretamente

- `~/.config/hypr/nixos.png`
- `~/.config/dunst/dunstrc.d/50-theme.conf` (symlink para o tema atual)
- `~/.config/hypr/scripts/screenshot-active-window.sh`
- `~/.config/hyfetch.json`
- `~/.config/wofi/style.css` (so importa `../current-theme/wofi-style.css`)
- `~/.config/themes/<nome>/*` (gerado por `home/themes.nix`)
- `~/.config/current-theme` (symlink de runtime; trocado por `theme-switch`)
- `$XDG_STATE_HOME/hyprpaper/hyprpaper.conf` (gerado por `apply-wallpaper`)
- `$XDG_STATE_HOME/theme-wallpaper/<tema>` (escolha de wallpaper por tema)
- `~/.config/openclaw/gateway.env`
- `.../Team Fortress 2/tf/cfg/overrides/*.cfg`, `tf/custom/mastercomfig-*.vpk` e `tf/custom/comfig-custom/cfg/app/*.cfg` (copiados por `home/tf2-cfg.nix`)
- `~/.oci/config` (symlink para `/run/agenix/oci_config`)
- `~/.oci/key.pem` (symlink para `/run/agenix/oci_key`)
- `/etc/antimicrox/controller-mouse.amgp`
- `/etc/antimicrox/player-toggle.sh`
- `/etc/antimicrox/disable-controller.sh`
- `/etc/profile.d/openai.sh`
- `/etc/profile.d/openclaw.sh`

## Comandos uteis

### Servicos no NixOracle (VPS)

| Servico | URL | Porta interna | Notas |
|---------|-----|---------------|-------|
| Homepage | `tadix.dev` | — | Site estatico |
| Forgejo | `git.tadix.dev` | `3000` | Git; token em `$FORGEJO_API_TOKEN` |
| Nextcloud 33 | `nc.tadix.dev` (era `nextcloud.tadix.dev` até 30/11/2026) | — | PostgreSQL local; admin: `ltadeu6` |
| JupyterLab | `jupyter.tadix.dev` | `8888` | Senha protegida |
| BioLab | `biolab.tadix.dev` | — | Site estatico do repo BioLab |
| Mosquitto (MQTT) | `tadix.dev:8883` | `8883` | So TLS (cert ACME do `tadix.dev`) e com senha; porta aberta no NixOS e na security list da OCI |

**Forgejo API:** base URL `https://git.tadix.dev/api/v1`. Token disponivel em `$FORGEJO_API_TOKEN` no ambiente de shell.
Exemplo: `curl -H "Authorization: token $FORGEJO_API_TOKEN" https://git.tadix.dev/api/v1/user`

**Git via SSH:** o usuario e `forgejo`, nao `git`. Esta instancia usa
`RUN_USER = forgejo` no `app.ini` e o usuario `git` **nao existe** no
sistema — tentar `git@git.tadix.dev:...` retorna `Permission denied
(publickey)` porque o sshd rejeita o usuario antes de olhar a chave. URL
correta: `forgejo@git.tadix.dev:<owner>/<repo>.git`. Se algum `~/.ssh/config`
tem `Host git.tadix.dev User git`, corrigir para `User forgejo`.

**Restic backup diario** → Oracle Object Storage (`bucket-20260526-1825`, regiao `sa-vinhedo-1`).
Itens salvos: dados do Nextcloud, repositorios do Forgejo, notebooks, dump PostgreSQL do Nextcloud.
Retencao: 7 diarios, 4 semanais, 3 mensais.
Fora do backup: `/var/lib/forgejo/data/repo-archive` (cache de zips). A cota do Object Storage
e ~20 GB; com ela cheia o restic nao grava nem o lock, e o `forget --prune` (que so roda depois
do backup) tambem nao roda: e preciso abrir espaco por fora. Ver com
`systemctl status restic-backups-vps` e `restic-vps snapshots --no-lock`.
Secrets de acesso: `/etc/restic-secrets/password` e `/etc/restic-secrets/s3-env` (nao sao agenix; provisionados manualmente no VPS).

**Mosquitto:** existe para o ESP32 de Wake-on-LAN de casa, que nao roda Tailscale, por isso o broker fica exposto na internet.
Usuarios: `wol-dongle` (ACL `readwrite wol-dongle/#`) e `ltadeu6` (`readwrite #`). Senhas em
`/etc/mosquitto-secrets/<usuario>` (root 0600, nao sao agenix, provisionadas manualmente) e copia no `pass` do Nixos em `mqtt/<usuario>`.
O usuario `mosquitto` entra no grupo `nginx` para ler o cert, e a renovacao do ACME recarrega o servico.
Teste: `mosquitto_sub -h tadix.dev -p 8883 --cafile /etc/ssl/certs/ca-certificates.crt -u ltadeu6 -P "$(pass show mqtt/ltadeu6 | head -1)" -t '#' -v`.
Nao use `--capath /etc/ssl/certs`: no NixOS o diretorio nao tem os links por hash e o cliente falha com "Protocol error".

### Deploy NixOracle (com snapshot automatica)

- `./deploy-oracle.sh`
- Requer `~/.oci/` configurado (gerado automaticamente pelo Home Manager apos rebuild local).
- Cria snapshot incremental do boot volume antes de cada deploy, mantendo no maximo 4.
- A conta Always Free tem cota de **5 backups de volume no total** (boot + block, todos
  os hosts; o `NixOracle2` tem 1). O script conta a cota da conta, apaga os snapshots
  mais antigos do proprio volume e espera chegarem a `TERMINATED` antes de criar o
  novo -- em `TERMINATING` eles ainda ocupam cota e o create falha com `LimitExceeded`.
  Se a cota estiver cheia so com backups de outros volumes, o script aborta sem deploy.

### Rebuild / apply

- `sudo nixos-rebuild switch --flake .#Nixos`
- NixOracle: `nixos-rebuild switch --flake .#NixOracle --target-host root@tadix.dev` (ou via `./deploy-oracle.sh`)
- NixOracle2: `nixos-rebuild switch --flake .#NixOracle2 --target-host root@144.33.9.33`
  (IP e efemero — muda a cada recriacao; confirme no painel da OCI)

### Notas sobre o `NixOracle2`

Host criado por `nixos-infect` (`github:elitak/nixos-infect`) sobre imagem
Ubuntu 24.04 da OCI (`Canonical-Ubuntu-24.04-2025.09.22-0`, mesma do
`NixOracle`). **A OCI nao esta na lista oficial de providers testados do
nixos-infect** — as notas abaixo foram apuradas em 2026-08-04/05 depois de
tres tentativas fracassadas.

- Shape `VM.Standard.E2.1.Micro`: 1 OCPU e 1 GB de RAM.
- Durante o `nixos-infect` e obrigatorio ter swap em disco (`/swapfile` 2 GB);
  com 1 GB de RAM o build morre por OOM. **Nao** referencie esse swapfile em
  `swapDevices`: o lustrate do primeiro boot move `/swapfile` para `/old-root`
  e a unidade de swap passaria a apontar para um caminho inexistente.
- A terceira chave em `sshAuthorizedKeys` (se ainda estiver la) e o par de API
  da OCI reaproveitado no bootstrap; trocar por chave SSH dedicada e remover.

#### Passe explicitamente `NIX_CHANNEL=nixos-25.11` (causa raiz de 2026-08-04)

**Este e o item mais importante deste bloco.**

O `NixOracle` foi infectado com `nixos-25.11` (default do script naquela data,
verificavel em `/root/.nix-channels` no host: `channels.nixos.org/nixos-25.11`).
Foi assim que ele bootou.

Em 2026-08-04 tres tentativas de infect passando `NIX_CHANNEL=nixos-26.05`
produziram **discos perfeitos que nunca bootaram**: `/nix/store` populado,
`grub.cfg` correto, `BOOTX64.EFI` valido, mas silencio total no boot. O que
muda entre canais e o modulo do bootloader do NixOS: o 26.05 grava
`grub.cfg` externo em `/kernels/...-bzImage` numa particao de boot separada da
Ubuntu, e essa combinacao especifica nao boota nesta shape. O 25.11 embute o
config no proprio `BOOTX64.EFI` (nao cria `grub.cfg` externo) e simplesmente
funciona.

**Regra:** ao rodar `nixos-infect` numa Ubuntu OCI, passe
`NIX_CHANNEL=nixos-25.11` explicitamente. Nao aceite o default evolutivo do
script. Depois do infect, um `nixos-rebuild switch --upgrade` local pode subir
para versoes mais novas sem problema (foi o que aconteceu no `NixOracle`, que
hoje esta em 26.05).

**Sintoma que confirma que voce caiu na armadilha:** desanexar o boot volume e
montar em outra instancia; se `/etc/NIXOS_LUSTRATE` ainda existir e nao houver
`/old-root`, o stage-2 do NixOS nunca rodou. E boot fail antes do kernel, nao
problema de rede nem sshd.

#### Diagnostico: o console serial da OCI nao serve

- `CaptureConsoleHistory` retorna `404` em `/content` e a conexao serial
  interativa entrega **0 bytes**, mesmo para o `NixOracle` saudavel servindo
  trafego. Silencio no console **nao e evidencia de nada**.
- Adicionar `console=ttyS0` em `boot.kernelParams` nao resolve isso. O
  `NixOracle`, que funciona, nao tem esse parametro.
- Diagnostico confiavel = desanexar boot volume + montar em outra instancia
  (runbook abaixo).

#### Runbook: resgatar um boot volume que nao boota

1. `STOP` na instancia quebrada; esperar `STOPPED`.
2. `DELETE /20160918/bootVolumeAttachments/{id}` e esperar `DETACHED`.
3. `POST /20160918/volumeAttachments` anexando o boot volume a **outra**
   instancia como `paravirtualized`.
4. Montar somente-leitura (`mount -o ro /dev/sdb1 /mnt/...`) e inspecionar.
5. Ao terminar, **nesta ordem**: `umount` →
   `echo 1 > /sys/block/sdb/device/delete` → só então pedir o detach na API.

A ordem do passo 5 nao e opcional. Se o host de resgate for uma maquina
infectada (sem Oracle Cloud Agent — ver secao acima), pedir o detach antes de
soltar o dispositivo no kernel deixa o attachment preso em `DETACHING` para
sempre; fazer o `device/delete` depois **nao** conserta.

#### Por que o control plane trava: nao existe Oracle Cloud Agent

**Causa raiz de praticamente todos os travamentos de API nestes hosts.**

As imagens Ubuntu da OCI trazem o **Oracle Cloud Agent** (snap
`oracle-cloud-agent`). O `nixos-infect` apaga isso no lustrate, e **nao existe
pacote equivalente no nixpkgs**. Confirmado no `NixOracle`: nenhuma unit,
nenhum binario, nenhum processo Oracle; `qemu-guest-agent` tambem ausente.

A OCI usa esse agente para receber confirmacao do guest em operacoes que
dependem de cooperacao de dentro da maquina:

| Operacao | O que a OCI espera | Sem agente |
|----------|--------------------|------------|
| `STOP` / `SOFTRESET` | agente confirma o shutdown | fica em `STOPPING` indefinidamente |
| detach de volume | agente confirma que o guest soltou o disco | fica em `DETACHING` indefinidamente |

**A maquina funciona normalmente.** O que quebra sao as operacoes de control
plane. Um host infectado serve trafego feliz enquanto a API mente sobre o
estado dele.

**Consequencias praticas:**

- **A ordem importa.** Antes de pedir detach pela API, solte o dispositivo
  dentro do guest: `umount` e depois
  `echo 1 > /sys/block/sdX/device/delete`. Fazer isso *depois* do detach nao
  desatola — em 2026-08-04 um attachment ficou preso em `DETACHING` por mais de
  3 h e sobreviveu a um reboot completo.
- Nao confie em `lifecycleState` para hosts infectados. Confirme por SSH.
- Evite `STOP`/`SOFTRESET` pela API nestes hosts. Se precisar parar, desligue
  por dentro (`poweroff`) e deixe a OCI observar a maquina sumir.
- Os guias de NixOS na OCI que existem por ai nao mencionam isto; assuma que
  qualquer host infectado tera esse comportamento.

Referencias:
- <https://docs.oracle.com/en-us/iaas/Content/Compute/Tasks/manage-plugins.htm>
- <https://discourse.nixos.org/t/looking-for-instructions-on-how-to-build-nixos-for-oci-cloud-images/40217>
- <https://mdleom.com/blog/2021/03/09/nixos-oracle/>

#### Armadilhas do control plane da OCI

Aprendidas gastando horas. **Verifique o sistema, nao o campo de status.**

- Um `volumeAttachment` pode ficar em `DETACHING` por horas e **sobreviver a um
  reboot** do host. Bloqueia delete do volume e novos attachments.
- O `lifecycleState` da instancia pode reportar `STOPPING` por dezenas de
  minutos enquanto o guest esta de pe, servindo trafego, com uptime crescente.
  Confirme por SSH antes de acreditar na API.
- `action=SOFTRESET` pode retornar `200` e so ter efeito **muito depois**. Nao
  conclua que falhou e emita um segundo comando por cima — foi assim que o
  `NixOracle` quase foi derrubado sem necessidade.
- Um **clone de boot volume nao pode ser anexado a uma instancia arbitraria**
  (`"It can only be attached to its parent instance"`). Para usar um clone e
  preciso **lancar uma instancia nova a partir dele**
  (`sourceDetails.sourceType = "bootVolume"`).
- Existe `bootVolumeQuota` no Always Free alem do limite de 200 GB: acumular
  volumes orfaos (terminar instancia com `preserveBootVolume=true`) esgota a
  cota e impede novos lancamentos.

#### Assinatura da API da OCI (se escrever ferramenta propria)

- Um `POST` com corpo vazio (endpoints `?action=STOP|START`) **ainda precisa**
  de `x-content-sha256`, `content-length: 0` e `content-type` presentes **e
  assinados**. Assinar como GET e enviar POST retorna `401`.
- O console serial exige `-o HostKeyAlgorithms=+ssh-rsa` e
  `-o PubkeyAcceptedAlgorithms=+ssh-rsa`; o OpenSSH moderno recusa por padrao.

#### Pre-requisitos do `nixos-infect` numa instancia recem-criada

- Espere o `cloud-init` terminar. Numa instancia com poucos minutos as listas do
  apt ainda nao existem, `apt-get install bzip2` falha e o `checkEnv` aborta com
  `ERROR: Missing bzcat`.
- Redirecionamento com `sudo` precisa ficar **dentro** do `sudo`:
  `sudo sh -c 'cmd > /var/log/x.log 2>&1'`. Escrito por fora, o shell chamador
  (usuario `ubuntu`) nao tem permissao em `/var/log` e o comando morre na hora.

### Temas

- `theme-switch` abre o seletor visual; `theme-switch gruvbox` troca direto.
- `theme-current` mostra o tema ativo; `theme-list` lista os 23.
- `wallpaper-switch` abre o seletor de wallpaper do tema; `--next` cicla.
- Nenhum deles precisa de rebuild.
- Para reimportar/atualizar as paletas do Omarchy, baixe os
  `themes/<nome>/colors.toml` de `omacom/omarchy` (branch `quattro`) e
  regenere `home/palettes.nix`.

### Validacao mais fiel do sistema

- `nix --extra-experimental-features 'nix-command flakes' build --print-out-paths '.#nixosConfigurations."Nixos".config.system.build.toplevel' --no-link`

### Parse basico de sintaxe Nix

- `nix-instantiate --parse hosts/Nixos/configuration.nix`
- `nix-instantiate --parse home/ltadeu6.nix`

### Procura estrutural

- `rg -n 'algum-termo' .`
- `rg --files`

### Doom Emacs

- Se mudar `configs/doom/init.el` ou `configs/doom/packages.el`, pode ser necessario rodar `doom sync`.

## Politica para mudancas

- Mantenha a logica declarativa no arquivo de origem:
  - sistema em `hosts/Nixos/configuration.nix`
  - usuario em `home/ltadeu6.nix`
  - apps em `configs/...`
- Se um arquivo em `configs/` estiver versionado e for publicado por `home.file`, prefira editar esse arquivo.
- Se um arquivo em `~/.config` e gerado via `.text` ou script inline, edite `home/ltadeu6.nix`.
- Nao reintroduza paths absolutos para o checkout do repo; o sistema atual foi limpo para evitar dependencia no local exato do projeto.
- Ao mexer com wallpapers, mantenha o asset dentro do repo ou em caminho controlado pelo Nix/Home Manager.
- Ao mexer com timers/servicos que fazem `git` ou `nix`, considere que o sandbox do agente pode falhar por escrita em cache; isso nao significa que a configuracao Nix esteja errada.

## Estado atual que agentes nao devem contradizer

- `configs/hypr/hyprpaper.conf` nao existe no repo; o hyprpaper.conf e gerado por tema.
- `configs/waybar/dracula.css` nao existe mais; as cores da waybar sao geradas por tema.
- `configs/wofi/style.css` nao existe mais; a fonte e `configs/wofi/style.css.in`.
- As cores do dunst nao ficam mais em `services.dunst.settings`; vem do tema.
- O tema do Doom nao e mais `doom-dracula` fixo; e o `doom-omarchy` gerado.
- `Transmission` nao esta configurado no sistema.
- `Syncthing` nao esta configurado no sistema.
- Os secrets do Syncthing foram removidos.
- O OpenClaw continua opcional e desligado por default.
- O wallpaper vem do tema ativo; `configs/hypr/nixos.png` e o wallpaper do `dracula`.
- O script `configs/waybar/spotify_status.sh` e a fonte real do status do Spotify no Waybar.
- A mira travada do TF2 e bug do SDL 3.4.14 do Steam Runtime (cache do ponteiro mestre do XInput2), nao grab perdido nem config do jogo; o antigo bind de resgate `$mainMod SHIFT, P` foi removido por nao ter efeito.

## Commits

- Sempre faca commit das mudancas feitas por agentes antes de encerrar a tarefa, salvo pedido explicito em contrario.
- Use mensagens curtas e descritivas em ingles.
- Se o GPG falhar, prefira desabilitar assinatura naquele commit em vez de bloquear a mudanca.

## Outer Wilds companion

- `home/ow-companion.nix`: servico de usuario `ow-companion` que roda `~/Projetos/Codigo/ow-companion/bridge/bridge.py` (codigo fora deste repo; editar e `systemctl --user restart ow-companion`, sem switch).
- Portas: `127.0.0.1:47780` (HTTP do mod) e `127.0.0.1:47777` (console do OWML). O OWML dentro do Wine trava no carregamento se `socketPort` apontar para porta sem ouvinte/0; o servico precisa estar no ar ao jogar com mods.
- O jogo (Lutris, prefixo `~/Games/none`) tem o OWML instalado direto no `Managed/` por `tools/owml-install` do projeto, porque o `OWML.Launcher.exe` quebra no Wine/Mono. Detalhes no README do projeto.
- `configs/hypr/hyprland.conf`: `render_unfocused` para `steam_app_*`, senao jogos do Proton congelam fora do workspace visivel.
