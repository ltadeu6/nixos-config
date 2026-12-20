{ lib, pkgs, ... }:
let
  sshAuthorizedKeys = [
    ''
      ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCtg8wYZkp59veN/+wiF/nD6cQimOctVL0TpIIPYNCibFsXvh3c20p0lGpHUxp+yZZxqToQxIKeQzgx2nwdlVqN7zxco9T9N4Kg3QlbFuUWZ0k1jovxcORkBEYSuJ0FM/KLN8zJIRgArm3diMqj9t0fYzCZCPJg2TPi7eziBnkCT3FiuZKI6C23oFPoDqt4z1Hl83VHJipn98vPJCJ43uyb5yNZoEnD2hPErdvwOiYB6FE8pSgqWPuHxgScgG5aM0RxnoyzVyEAk5mQ1aeEr2F2gp/R4ApvYu5bF3iCEgg/17DvkyRpDz5WkOXr/r7c4Lbt3NwM5moAnomAVYySwITmmezBIovJC96LR3zMF90Bwt3rcCIhm1ahmFKSaf3HasERVz9zJAnP+WncEeJWvrO91qCQxqq1pw4CR1Shk+PvjXJUEfTmWGoXnNPlO6y2NevXKwWzX6HDumqVLM486+eQUsQZ9L9dhVNI2B5FxPKL2OvR0WWjoPO9yiPouHO7bb0= u0_a254@localhost
    ''
    ''
      ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBitXAExTzEy48juhqlKANx/oYqnxpR7J6BCKsBXt8iH ltadeu6@nixos
    ''
    # Chave usada pelo bootstrap deste host (mesma do par de API da OCI).
    # TODO: rotacionar para uma chave SSH dedicada e remover esta entrada.
    ''
      ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCSVWCYyh32wJdjk6YfwSgAQcvzunta1C2RTrLWfyzief7D1D86Kc+jpvaULllrP8+ZfTiEOecUfj37HJAxtO6ZIje/ZdZVGObgDH8m7eaNSTR14VKNnlgz+gwx9plskUj4hwwncgssKWjQfObNKlwo2oePKI9Y9Q78ag5n2mm7HKT7PbdbBEzeN88oe9mMw92tLSmPI8wSi0FHxQOptHscvyyWV4wgIFpW8Xnc+Lk2vbR9s9vA5LAtH754aDBw4WqW/3neT4cS5sd9+8f/FxdG41NJAzJUkg/XZevGABH6GojMKfdycveH/9NueNggwFY9b1MDke8+Pm2FhXIkDFtt
    ''
  ];
in {
  imports = [
    ./hardware-configuration.nix
  ];

  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (lib.getName pkg) [ "claude-code" ];

  environment.systemPackages = with pkgs; [
    acl
    attr
    bashInteractive
    binutils
    bubblewrap
    bzip2
    coreutils
    curl
    diffutils
    dnsutils
    dos2unix
    duckdb
    fd
    file
    findutils
    gawk
    gh
    git
    gnugrep
    gnused
    gnutar
    gzip
    htop
    iproute2
    iputils
    jq
    less
    lsof
    man-db
    man-pages
    nano
    nettools
    neovim
    # Requisito de runtime do plugin openai-codex: os hooks e o companion sao
    # .mjs. Estava instalado so imperativamente em ~/.nix-profile; se sumir de
    # la, os hooks falham como "node: command not found".
    nodejs
    openssh
    openssl
    poppler-utils
    procps
    psmisc
    python3
    ripgrep
    rsync
    sqlite
    strace
    tcpdump
    tmux
    tree
    unzip
    vim
    wget
    which
    xz
    zip
    zstd

    unstable.claude-code
    unstable.codex
  ];

  services.logrotate.checkConfig = false;

  # Kryoto Desktop Patchbay: saves e conquistas do Kryoto no lugar da conta
  # kryo.to. Servidor de referencia do upstream (MIT, kryoto-desktop v0.4.2,
  # tools/patchbay-server.mjs). Escuta so pelo tailnet (8787 nao abre na
  # interface publica); o acesso publico e https://kryoto.tadix.dev, proxy
  # no nginx do NixOracle. Token gerado no primeiro start em
  # /var/lib/kryoto-patchbay/token (fora do repo e do store).
  users.groups.kryoto-patchbay = { };
  users.users.kryoto-patchbay = {
    isSystemUser = true;
    group = "kryoto-patchbay";
  };
  systemd.services.kryoto-patchbay = {
    description = "Kryoto Patchbay (saves e conquistas)";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment = {
      PATCHBAY_DIR = "/var/lib/kryoto-patchbay/data";
      PATCHBAY_PORT = "8787";
      # Os links de upload/download que o servidor entrega apontam para ca.
      PATCHBAY_PUBLIC_URL = "https://kryoto.tadix.dev";
    };
    script = ''
      umask 077
      tok=/var/lib/kryoto-patchbay/token
      [ -s "$tok" ] || ${pkgs.openssl}/bin/openssl rand -hex 32 > "$tok"
      PATCHBAY_TOKEN=$(cat "$tok") exec ${pkgs.nodejs}/bin/node ${../../configs/kryoto-patchbay/patchbay-server.mjs}
    '';
    serviceConfig = {
      User = "kryoto-patchbay";
      Group = "kryoto-patchbay";
      StateDirectory = "kryoto-patchbay";
      StateDirectoryMode = "0700";
      Restart = "on-failure";
      MemoryHigh = "250M";
      MemoryMax = "400M";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
    };
  };

  boot.tmp.cleanOnBoot = true;

  # Acesso as coisas servidas nesta box (previews, painel) fica no tailnet, nao
  # na internet: evita mexer na security list da OCI e nao expoe porta publica.
  services.tailscale.enable = true;

  networking = {
    hostName = "NixOracle2";
    domain = "";
    useDHCP = true;
    # A interface publica continua so com SSH. Portas de servico sao alcancaveis
    # apenas via tailscale0, que e confiavel por inteiro.
    firewall.allowedTCPPorts = [ 22 ];
    firewall.trustedInterfaces = [ "tailscale0" ];
  };

  time.timeZone = "America/Sao_Paulo";

  # 1 GB de RAM nesta shape; zram basta enquanto os rebuilds forem feitos
  # remotamente. O /swapfile de 2 GB do bootstrap foi para /old-root pelo
  # lustrate; nao referencie ele em swapDevices.
  zramSwap.enable = true;

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };

  programs.fish.enable = true;

  users.users.root.openssh.authorizedKeys.keys = sshAuthorizedKeys;
  users.users.ltadeu6 = {
    isNormalUser = true;
    description = "Lucas Tadeu";
    extraGroups = [ "wheel" ];
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = sshAuthorizedKeys;
  };

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    auto-optimise-store = true;
  };

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  # O infect subiu esta maquina no canal 25.11 (unico canal comprovadamente
  # funcional nesta shape - ver AGENTS.md). system.stateVersion segue esse
  # canal ate um upgrade explicito.
  system.stateVersion = "25.11";
}
