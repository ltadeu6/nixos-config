# Liga o PC de casa quando chega tarefa no Nextcloud com ele desligado.
# O nc-tarefas do PC publica /var/lib/acordar-pc/vistos.json por ssh (root);
# ver configs/nc-tarefas/acordar-pc.py e "Tarefas do Nextcloud" no AGENTS.md.
{ pkgs, ... }:

{
  users.groups.acordar-pc = { };
  users.users.acordar-pc = {
    isSystemUser = true;
    group = "acordar-pc";
    extraGroups = [ "nextcloud" ]; # so leitura dos arquivos
  };

  systemd.services.acordar-pc = {
    description = "Liga o PC pelo dongle quando chega tarefa no Nextcloud";
    wantedBy = [ "multi-user.target" ];
    after = [ "mosquitto.service" ];
    path = [ pkgs.mosquitto ];
    environment = {
      NC_TAREFA_PY = "${../../configs/nc-tarefas/nc-tarefa.py}";
      HOME = "/var/lib/acordar-pc";
      XDG_CONFIG_HOME = "/run/acordar-pc";
      PYTHONDONTWRITEBYTECODE = "1";
    };
    # As opcoes do mosquitto_pub/sub vao num arquivo para a senha nao aparecer no `ps`.
    # Loopback: o nome do certificado (tadix.dev) nao confere com localhost.
    preStart = ''
      umask 077
      for p in mosquitto_pub mosquitto_sub; do
        {
          printf '%s\n' '-h localhost' '-p 8883' '--cafile /etc/ssl/certs/ca-certificates.crt' '--insecure' '-u wol-dongle'
          printf -- '-P %s\n' "$(cat "$CREDENTIALS_DIRECTORY/mqtt")"
        } > "$XDG_CONFIG_HOME/$p"
      done
    '';
    serviceConfig = {
      ExecStart = "${pkgs.python3}/bin/python3 ${../../configs/nc-tarefas/acordar-pc.py}";
      User = "acordar-pc";
      Group = "acordar-pc";
      LoadCredential = "mqtt:/etc/mosquitto-secrets/wol-dongle";
      StateDirectory = "acordar-pc";
      RuntimeDirectory = "acordar-pc";
      RuntimeDirectoryMode = "0700";
      Restart = "always";
      RestartSec = "60s";
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
      MemoryMax = "100M";
    };
  };
}
