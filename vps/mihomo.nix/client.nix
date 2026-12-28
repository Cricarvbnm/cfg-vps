{
  config,
  lib,
  pkgs,
  ...
}:
let
  subRoutes = config.sops.secrets."mihomo/caddy_routes".path;

  deployClient = pkgs.writeShellApplication {
    name = "deploy-mihomo-client";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gnutar
      gzip
    ];
    text = builtins.readFile ./deploy-client.sh;
  };
in
{
  sops.secrets = {
    # Encrypted Mihomo subscription archive.
    mihomo-client = {
      sopsFile = ../../secrets/cfg-mihomo/client.tar.gz;
      format = "binary";
      owner = "root";
      group = "root";
      mode = "0640";
      restartUnits = [ "mihomo-client.service" ];
    };

    # Encrypted Caddyfile snippet for subscription routes.
    "mihomo/caddy_routes" = {
      owner = config.services.caddy.user;
      group = config.services.caddy.group;
      mode = "0400";
      reloadUnits = [ "caddy.service" ];
    };
  };

  systemd.services.mihomo-client = {
    description = "Deploy Mihomo subscription archive contents";
    wantedBy = [ "sops-install-secrets.service" ];
    wants = [ "sops-install-secrets.service" ];
    after = [ "sops-install-secrets.service" ];
    before = [ "caddy.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      UMask = "0027";
      ExecStart =
        "${deployClient}/bin/deploy-mihomo-client "
        + lib.escapeShellArgs [
          config.sops.secrets.mihomo-client.path
          "/srv/mihomo"
          "root"
          config.services.caddy.group
        ];
    };
  };

  services.caddy = {
    virtualHosts = {
      "{$DOMAIN}".extraConfig = ''
        import ${subRoutes}
      '';

      # Legacy subscription endpoint on :8443.
      "https://{$DOMAIN}:8443" = {
        logFormat = null;
        extraConfig = ''
          import duckdns_tls
          import ${subRoutes}
        '';
      };
    };

    wildcard.routes.sub = ''
      import ${subRoutes}
    '';
  };

  systemd.services.caddy = {
    wants = [ "mihomo-client.service" ];
    after = [ "mihomo-client.service" ];
    serviceConfig.ExecStartPre = [ "${pkgs.coreutils}/bin/test -d /srv/mihomo" ];
  };
}
