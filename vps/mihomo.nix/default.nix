{
  config,
  lib,
  pkgs,
  ...
}:
let
  caddyCertDir = "${config.services.caddy.dataDir}/certs";
  mihomoBin = lib.getExe pkgs.mihomo;
  mihomoArgs = "-d /var/lib/mihomo -f ${config.sops.secrets.mihomo-server.path}";

  watchMihomoCert = pkgs.writeShellApplication {
    name = "mihomo-cert-watch";
    runtimeInputs = with pkgs; [
      coreutils
      gawk
      systemd
    ];
    text = builtins.readFile ./cert-watch.sh;
  };
in
{
  imports = [
    ./client.nix
  ];

  users.groups.mihomo = { };
  users.users.mihomo = {
    isSystemUser = true;
    group = "mihomo";
  };

  # Encrypted Mihomo server config.
  sops.secrets.mihomo-server = {
    sopsFile = ../../secrets/cfg-mihomo/server.yaml;
    format = "yaml";
    key = "data";
    owner = "root";
    group = "mihomo";
    mode = "0640";
    restartUnits = [ "mihomo.service" ];
  };

  # Symlink certs from systemd's LoadCredential directory.
  systemd.tmpfiles.rules = [
    "d /var/lib/mihomo 0750 mihomo mihomo -"
    "L+ /var/lib/mihomo/server.crt - - - - /run/credentials/mihomo.service/server.crt"
    "L+ /var/lib/mihomo/server.key - - - - /run/credentials/mihomo.service/server.key"
  ];

  systemd.services.mihomo = {
    description = "Mihomo proxy";
    wantedBy = [ "multi-user.target" ];
    wants = [
      "sops-install-secrets.service"
      "network-online.target"
      "caddy.service"
    ];
    after = [
      "sops-install-secrets.service"
      "network-online.target"
      "caddy.service"
    ];
    serviceConfig = {
      User = "mihomo";
      Group = "mihomo";
      StateDirectory = "mihomo";
      StateDirectoryMode = "0750";
      WorkingDirectory = "/var/lib/mihomo";
      # Allow binding UDP 443.
      AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
      # Read Caddy's 0600 certs as root and expose them to mihomo.
      LoadCredential = [
        "server.crt:${caddyCertDir}/root.crt"
        "server.key:${caddyCertDir}/root.key"
      ];
      ExecStartPre = "${mihomoBin} -t ${mihomoArgs}";
      ExecStart = "${mihomoBin} ${mihomoArgs}";
      Restart = "on-failure";
      RestartSec = "5s";
    };
  };

  # Daily hash check: inotify on symlinks misses CertMagic target replacements.
  systemd.services.mihomo-cert-watch = {
    description = "Restart Mihomo when Caddy renews the root TLS certificate";
    serviceConfig = {
      Type = "oneshot";
      CacheDirectory = "mihomo-cert-watch";
      ExecStart =
        "${watchMihomoCert}/bin/mihomo-cert-watch "
        + lib.escapeShellArgs [
          "${caddyCertDir}/root.crt"
          "/var/cache/mihomo-cert-watch/sha256"
        ];
    };
  };

  systemd.timers.mihomo-cert-watch = {
    description = "Daily check for Caddy TLS certificate renewal";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };
  };

  services.caddy = {
    globalConfig = ''
      # Disable HTTP/3 to leave UDP 443 for Mihomo.
      servers {
        protocols h1 h2
      }
    '';

    wildcard.routes.mihomo = ''
      # Authenticated by Mihomo's Bearer secret.
      reverse_proxy 127.0.0.1:9090
    '';
  };
}
