{
  config,
  lib,
  pkgs,
  ...
}:
let
  caddyCertDir = "${config.services.caddy.dataDir}/certs";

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
}
