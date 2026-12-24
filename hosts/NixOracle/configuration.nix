{ pkgs, config, lib, ... }:
let
  username = "ltadeu6";
  sshAuthorizedKeys = [
    ''
      ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCtg8wYZkp59veN/+wiF/nD6cQimOctVL0TpIIPYNCibFsXvh3c20p0lGpHUxp+yZZxqToQxIKeQzgx2nwdlVqN7zxco9T9N4Kg3QlbFuUWZ0k1jovxcORkBEYSuJ0FM/KLN8zJIRgArm3diMqj9t0fYzCZCPJg2TPi7eziBnkCT3FiuZKI6C23oFPoDqt4z1Hl83VHJipn98vPJCJ43uyb5yNZoEnD2hPErdvwOiYB6FE8pSgqWPuHxgScgG5aM0RxnoyzVyEAk5mQ1aeEr2F2gp/R4ApvYu5bF3iCEgg/17DvkyRpDz5WkOXr/r7c4Lbt3NwM5moAnomAVYySwITmmezBIovJC96LR3zMF90Bwt3rcCIhm1ahmFKSaf3HasERVz9zJAnP+WncEeJWvrO91qCQxqq1pw4CR1Shk+PvjXJUEfTmWGoXnNPlO6y2NevXKwWzX6HDumqVLM486+eQUsQZ9L9dhVNI2B5FxPKL2OvR0WWjoPO9yiPouHO7bb0= u0_a254@localhost
    ''
    ''
      ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBitXAExTzEy48juhqlKANx/oYqnxpR7J6BCKsBXt8iH ltadeu6@nixos
    ''
  ];
  jupyterEnv = pkgs.python3.withPackages (ps:
    with ps; [
      ipykernel
      ipython
      jupyterlab
      matplotlib
      numpy
      pandas
    ]);
  site = pkgs.runCommand "tadix-site" { } ''
    mkdir -p $out/en
    cp ${./site/index.html} $out/index.html
    cp ${./site/en/index.html} $out/en/index.html
    cp ${./site/style.css} $out/style.css
  '';
  biolabSrc = pkgs.fetchFromGitea {
    domain = "git.tadix.dev";
    owner = "ltadeu6";
    repo = "BioLab";
    rev = "eed063f16c8dd9248529a864840c30171feacdc2";
    hash = "sha256-Uot/ETx+RpBtNZG/0BsZxcXinPZGEDoUJSAFLIg4j9E=";
  };
in {
  imports = [
    ./hardware-configuration.nix
    ./acordar-pc.nix
  ];

  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (lib.getName pkg) [
      "claude-code"
    ];

  environment.systemPackages = with pkgs; [
    claude-code
    curl
    fd
    git
    htop
    jupyterEnv
    neovim
    restic
    ripgrep
    starship
    tmux
    unstable.codex
    wget
  ];

  services.logrotate.checkConfig = false;

  boot.tmp.cleanOnBoot = true;
  zramSwap = {
    enable = true;
    memoryPercent = 100;
  };

  systemd.coredump.settings.Coredump = {
    Storage = "none";
    ProcessSizeMax = 0;
  };

  services.restic.backups.vps = {
    initialize = true;
    repository = "s3:https://axpppq49fptv.compat.objectstorage.sa-vinhedo-1.oraclecloud.com/bucket-20260526-1825";
    passwordFile = "/etc/restic-secrets/password";
    environmentFile = "/etc/restic-secrets/s3-env";
    paths = [
      "/var/lib/nextcloud/data"
      "/var/lib/forgejo"
      "/home/${username}/notebooks"
      "/var/backup"
    ];
    # zips que o Forgejo gera na hora e recria quando alguem pede; em 11/2026 os robos
    # encheram a pasta (18 GB), o backup estourou a cota da Oracle e parou por 6 semanas
    exclude = [ "/var/lib/forgejo/data/repo-archive" ];
    backupPrepareCommand = ''
      ${pkgs.util-linux}/bin/runuser -u postgres -- \
        ${config.services.postgresql.package}/bin/pg_dump nextcloud \
        > /var/backup/nextcloud-db.sql
      # Treinador: cópia consistente do SQLite (WAL) com a API de backup.
      if [ -f /var/lib/treinador/treino.db ]; then
        ${pkgs.sqlite}/bin/sqlite3 /var/lib/treinador/treino.db \
          ".backup /var/backup/treino.db"
        chmod 600 /var/backup/treino.db
      fi
    '';
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
      "--keep-monthly 3"
    ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };
  };

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
  nix.optimise.automatic = true;

  nix.settings.require-sigs = false;

  networking.hostName = "NixOracle";
  networking.domain = "";

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };

  systemd.tmpfiles.rules = [
    "d /home/${username}/notebooks 0750 ${username} users -"
    "d /etc/nextcloud-secrets 0750 nextcloud nextcloud -"
    "d /etc/restic-secrets 0700 root root -"
    "d /etc/mosquitto-secrets 0700 root root -"
    "d /var/backup 0700 root root -"
    # APKs do Fisgada (servidos em fish.tadix.dev); enviados por ~/Projetos/Android/Fisgada/publish.sh
    "d /var/lib/fisgada 0755 root root -"
  ];

  environment.etc."jupyter/jupyter_server_config.py".text = ''
    c.ServerApp.ip = "127.0.0.1"
    c.ServerApp.port = 8888
    c.ServerApp.open_browser = False
    c.ServerApp.allow_remote_access = True
    c.ServerApp.root_dir = "/home/${username}/notebooks"
    c.PasswordIdentityProvider.hashed_password = "argon2:$argon2id$v=19$m=10240,t=10,p=8$aEgLh24uXxt6zrk9ndQM2Q$U4bfEybs+dRNl1cBPUOInen6nXShOIjWd67LmuGar1Q"
    c.PasswordIdentityProvider.password_required = True
  '';

  services.tailscale.enable = true;

  networking.firewall.allowedTCPPorts = [ 80 443 8883 ];
  networking.firewall.allowedUDPPorts = [ 41641 ];
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  # MQTT para o ESP32 de casa (Wake-on-LAN do PC Nixos). O ESP32 não roda Tailscale,
  # então o broker fica na internet: só TLS (8883, cert do tadix.dev) e só com senha.
  # A porta 8883 também precisa estar liberada na security list da OCI.
  # Senhas: /etc/mosquitto-secrets/<usuário> (root 0600, provisionadas à mão,
  # cópia no `pass` do Nixos em mqtt/<usuário>).
  services.mosquitto = {
    enable = true;
    listeners = [{
      port = 8883;
      settings = {
        certfile = "/var/lib/acme/tadix.dev/fullchain.pem";
        keyfile = "/var/lib/acme/tadix.dev/key.pem";
      };
      users = {
        # o dongle ESPHome publica e assina só no próprio prefixo
        wol-dongle = {
          passwordFile = "/etc/mosquitto-secrets/wol-dongle";
          acl = [ "readwrite wol-dongle/#" ];
        };
        # celular, scripts e o nc-tarefas
        ltadeu6 = {
          passwordFile = "/etc/mosquitto-secrets/ltadeu6";
          acl = [ "readwrite #" ];
        };
      };
    }];
  };
  # o cert do tadix.dev é acme:nginx 0640
  users.users.mosquitto.extraGroups = [ "nginx" ];
  security.acme.certs."tadix.dev".reloadServices = [ "mosquitto.service" ];

  # Treinador Conectado: API + MCP + PWA em treino.tadix.dev (módulo do flake ~/Projetos/treino).
  # Token em /var/lib/treinador/token, gerado no primeiro start.
  services.treinador = {
    enable = true;
    domain = "treino.tadix.dev";
  };

  security.acme = {
    acceptTerms = true;
    defaults.email = "ltadeu6@gmail.com";
  };

  services.nginx = {
    enable = true;
    virtualHosts."tadix.dev" = {
      enableACME = true;
      forceSSL = true;
      root = "${site}";
    };
    virtualHosts."nc.tadix.dev" = {
      enableACME = true;
      forceSSL = true;
    };
    virtualHosts."git.tadix.dev" = let
      forgejoProxy = ''
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        client_max_body_size 500m;
      '';
    in {
      enableACME = true;
      forceSSL = true;
      # robôs da Alibaba Cloud (47.x, 8.208/12, user-agent de Chrome falso) baixavam
      # zip/tar.gz/bundle de cada commit e subpasta: ~7 GB de repo-archive a cada 20 min
      # (disco cheio em 07/2026, 10/11 e 12/11/2026)
      extraConfig = ''
        deny 47.74.0.0/15;
        deny 47.76.0.0/14;
        deny 47.80.0.0/12;
        deny 47.235.0.0/16;
        deny 47.236.0.0/14;
        deny 47.240.0.0/12;
        deny 8.208.0.0/12;
      '';
      locations."/" = {
        proxyPass = "http://127.0.0.1:3000";
        proxyWebsockets = true;
        extraConfig = forgejoProxy;
      };
      # o fetchFromGitea do biolabSrc (acima) baixa daqui
      locations."^~ /ltadeu6/BioLab/archive/" = {
        proxyPass = "http://127.0.0.1:3000";
        extraConfig = forgejoProxy;
      };
      # demais archives (zip/tar.gz/bundle) só pela Tailscale ou pelo próprio servidor
      locations."~ ^/[^/]+/[^/]+/archive/" = {
        proxyPass = "http://127.0.0.1:3000";
        extraConfig = ''
          allow 127.0.0.1;
          allow ::1;
          allow 100.64.0.0/10;
          deny all;
        '' + forgejoProxy;
      };
    };
    virtualHosts."biolab.tadix.dev" = {
      enableACME = true;
      forceSSL = true;
      root = "${biolabSrc}/www";
    };
    # Fisgada (despertador Android): a raiz baixa direto o APK assinado mais recente.
    # Arquivos em /var/lib/fisgada (fisgada.apk -> fisgada-X.Y.Z.apk), fora do Nix store
    # para atualizar sem redeploy.
    virtualHosts."fish.tadix.dev" = {
      enableACME = true;
      forceSSL = true;
      root = "/var/lib/fisgada";
      extraConfig = ''
        types { application/vnd.android.package-archive apk; text/plain sha256; }
        autoindex off;
      '';
      locations."= /" = {
        tryFiles = "/fisgada.apk =404";
        extraConfig = ''
          add_header Content-Disposition 'attachment; filename="fisgada.apk"';
          add_header Cache-Control "no-cache";
        '';
      };
      locations."~ \\.apk$".extraConfig = ''
        add_header Content-Disposition 'attachment';
      '';
    };
    # Destravar Excel: página 100% estática que remove proteções NÃO
    # criptografadas (planilha, pasta de trabalho, senha de modificação) de
    # arquivos .xlsx/.xlsm. Todo o processamento roda no navegador (JSZip
    # vendorizado); o servidor só entrega os arquivos estáticos.
    virtualHosts."excel.tadix.dev" = {
      enableACME = true;
      forceSSL = true;
      root = "${./excel}";
    };
    virtualHosts."jupyter.tadix.dev" = {
      enableACME = true;
      forceSSL = true;
      locations."/" = {
        proxyPass = "http://127.0.0.1:8888";
        proxyWebsockets = true;
        extraConfig = ''
          proxy_set_header Host $host;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_read_timeout 300s;
        '';
      };
    };
  };

  services.nextcloud = {
    enable = true;
    package = pkgs.nextcloud33;
    hostName = "nc.tadix.dev";
    https = true;
    database.createLocally = true;
    config = {
      adminuser = "ltadeu6";
      adminpassFile = "/etc/nextcloud-secrets/admin-password";
      dbtype = "pgsql";
    };
    phpOptions."opcache.interned_strings_buffer" = "16";
    poolSettings = {
      pm = "ondemand";
      "pm.max_children" = 4;
      "pm.process_idle_timeout" = "20s";
      "pm.max_requests" = 200;
    };
    settings = {
      default_phone_region = "BR";
      maintenance_window_start = 1;
    };
  };

  systemd.services.nextcloud-minimize = {
    description = "Configure Nextcloud for minimal file-storage use";
    after = [ "nextcloud-setup.service" ];
    requires = [ "nextcloud-setup.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "nextcloud";
      Group = "nextcloud";
    };
    unitConfig.X-Restart-Triggers = [
      (builtins.toFile "nextcloud-minimize-trigger" ''
        defaultapp=files
        disabled=activity,calendar,contacts,dashboard,firstrunwizard,photos,weather_status,circles,recommendations,user_status,systemtags
        theme=dark,#7aa2f7,plain
        repair=mimetypes
      '')
    ];
    script = ''
      set -eu
      occ=/run/current-system/sw/bin/nextcloud-occ

      $occ config:system:set defaultapp --value=files

      for app in activity calendar contacts dashboard firstrunwizard photos weather_status circles recommendations user_status systemtags; do
        $occ app:disable "$app" 2>/dev/null || true
      done

      $occ config:app:set theming defaultColorScheme --value=dark
      $occ config:app:set theming color --value="#7aa2f7"
      $occ config:app:set theming background --value="plain"
      $occ config:app:set theming name --value="Files"
      $occ config:app:set theming slogan --value=""

      $occ maintenance:repair --include-expensive
    '';
  };

  services.forgejo = {
    enable = true;
    database.type = "sqlite3";
    settings = {
      server = {
        DOMAIN = "git.tadix.dev";
        ROOT_URL = "https://git.tadix.dev";
        HTTP_PORT = 3000;
        SSH_DOMAIN = "git.tadix.dev";
      };
      service.DISABLE_REGISTRATION = true;
      log.LEVEL = "Warn";
      # o cache de repo-archive crescia sem limite (29 GB em 07/2026, 26 GB em 11/2026) e enchia o disco;
      # o bloqueio principal está no nginx (git.tadix.dev); isto é a segunda proteção
      "cron.archive_cleanup" = {
        ENABLED = true;
        RUN_AT_START = true;
        SCHEDULE = "@every 2h";
        OLDER_THAN = "2h";
      };
    };
  };

  services.journald.extraConfig = ''
    SystemMaxUse=500M
  '';

  systemd.services.jupyter-lab = {
    description = "Single-user JupyterLab";
    after = [ "network.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      User = username;
      Group = "users";
      WorkingDirectory = "/home/${username}/notebooks";
      Restart = "on-failure";
      RestartSec = 5;
      MemoryHigh = "320M";
      MemoryMax = "420M";
      MemorySwapMax = "256M";
      ExecStart =
        "${jupyterEnv}/bin/jupyter-lab --config=/etc/jupyter/jupyter_server_config.py";
    };
  };

  programs.fish = {
    enable = true;
    interactiveShellInit = ''
      set -g fish_greeting
    '';
  };
  programs.git.enable = true;
  programs.htop.enable = true;
  programs.neovim = {
    enable = true;
    defaultEditor = true;
  };
  programs.starship.enable = true;

  users.defaultUserShell = pkgs.fish;
  users.users.root.openssh.authorizedKeys.keys = sshAuthorizedKeys;
  users.users.${username} = {
    isNormalUser = true;
    description = "Lucas Tadeu";
    extraGroups = [ "wheel" ];
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = sshAuthorizedKeys;
  };

  system.stateVersion = "23.11";
}
