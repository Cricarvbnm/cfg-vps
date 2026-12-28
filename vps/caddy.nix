{
  config,
  nixosModulesPath,
  pkgs,
  ...
}:
let
  # Export stable symlinks so downstream services (e.g. Mihomo via LoadCredential)
  # do not need to know $DOMAIN or CertMagic's internal directory layout.
  linkCaddyCerts = pkgs.writeShellApplication {
    name = "caddy-link-certs";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      cert_dir="${config.services.caddy.dataDir}/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/''${DOMAIN}"
      mkdir -p "${config.services.caddy.dataDir}/certs"
      ln -sfn "''${cert_dir}/''${DOMAIN}.crt" "${config.services.caddy.dataDir}/certs/root.crt"
      ln -sfn "''${cert_dir}/''${DOMAIN}.key" "${config.services.caddy.dataDir}/certs/root.key"
    '';
  };
in
{
  imports = [
    (nixosModulesPath + "/services/web-servers/caddy/default.nix")
    ../modules/caddy-wildcard.nix
  ];

  sops.secrets."caddy/duckdns_token" = { };

  sops.templates."caddy.env" = {
    content = ''
      DOMAIN=${config.sops.placeholder.domain}
      DUCKDNS_TOKEN=${config.sops.placeholder."caddy/duckdns_token"}
    '';
    owner = config.services.caddy.user;
    group = config.services.caddy.group;
    mode = "0400";
    restartUnits = [ "caddy.service" ];
  };

  services.caddy = {
    enable = true;
    package = pkgs.caddy.withPlugins {
      plugins = [ "github.com/caddy-dns/duckdns@v0.5.0" ];
      hash = "sha256-jSavcX0BjQRJZr8bJGy/mMPfLYYwlX+PeWc1IAzAZMM=";
    };
    environmentFile = config.sops.templates."caddy.env".path;

    extraConfig = ''
      (duckdns_tls) {
        tls {
          issuer acme {
            dir https://acme-v02.api.letsencrypt.org/directory
            dns duckdns {$DUCKDNS_TOKEN}
          }
        }
      }
    '';

    virtualHosts = {
      "{$DOMAIN}" = {
        logFormat = null;
        extraConfig = ''
          import duckdns_tls
        '';
      };

      "*.{$DOMAIN}".extraConfig = ''
        import duckdns_tls
      '';
    };

    wildcard.domain = "{$DOMAIN}";
  };

  systemd.services.caddy = {
    wants = [ "sops-install-secrets.service" ];
    after = [ "sops-install-secrets.service" ];
    serviceConfig.ExecStartPre = [ "${linkCaddyCerts}/bin/caddy-link-certs" ];
  };
}
