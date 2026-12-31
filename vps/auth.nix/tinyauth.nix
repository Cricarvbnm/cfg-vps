{
  config,
  lib,
  nixosModulesPath,
  ...
}:
let
  domain = config.sops.placeholder.domain;
  idUrl = "https://id.${domain}";
  authUrl = "https://auth.${domain}";
in
{
  imports = [
    (nixosModulesPath + "/services/security/tinyauth.nix")
  ];

  sops.secrets = {
    "tinyauth/pocketid_client_id" = { };
    "tinyauth/pocketid_client_secret" = { };
  };

  sops.templates."tinyauth.env" = {
    content = ''
      TINYAUTH_APPURL=${authUrl}
      TINYAUTH_OAUTH_PROVIDERS_POCKETID_AUTHURL=${idUrl}/authorize
      TINYAUTH_OAUTH_PROVIDERS_POCKETID_TOKENURL=${idUrl}/api/oidc/token
      TINYAUTH_OAUTH_PROVIDERS_POCKETID_USERINFOURL=${idUrl}/api/oidc/userinfo
      TINYAUTH_OAUTH_PROVIDERS_POCKETID_REDIRECTURL=${authUrl}/api/oauth/callback/pocketid
      TINYAUTH_OAUTH_PROVIDERS_POCKETID_CLIENTID=${config.sops.placeholder."tinyauth/pocketid_client_id"}
      TINYAUTH_OAUTH_PROVIDERS_POCKETID_CLIENTSECRET=${
        config.sops.placeholder."tinyauth/pocketid_client_secret"
      }
    '';
    owner = config.services.tinyauth.user;
    group = config.services.tinyauth.group;
    mode = "0400";
    restartUnits = [ "tinyauth.service" ];
  };

  services.tinyauth = {
    enable = true;
    settings = {
      SERVER_ADDRESS = "127.0.0.1";
      # Overridden at runtime by tinyauth.env so the domain stays out of /nix/store.
      APPURL = "";
      AUTH_TRUSTEDPROXIES = "127.0.0.1/32,::1/128";
      OAUTH_PROVIDERS_POCKETID_SCOPES = "openid email profile groups";
      OAUTH_AUTOREDIRECT = "pocketid";
    };
  };

  systemd.services.tinyauth = rec {
    wants = [
      "sops-install-secrets.service"
      "pocket-id.service"
    ];
    after = wants;
    # Load after upstream settingsFile so TINYAUTH_APPURL overrides the empty default.
    serviceConfig.EnvironmentFile = lib.mkAfter [
      config.sops.templates."tinyauth.env".path
    ];
  };

  services.caddy = {
    extraConfig = ''
      (tinyauth_forwarder) {
        forward_auth 127.0.0.1:3000 {
          uri /api/auth/caddy
          copy_headers Remote-User Remote-Groups Remote-Email Remote-Name
        }
      }
    '';

    wildcard.routes = {
      auth = "reverse_proxy 127.0.0.1:3000";
      whoami = ''
        import tinyauth_forwarder
        respond <<EOF 200
          user={http.request.header.Remote-User} email={http.request.header.Remote-Email} groups={http.request.header.Remote-Groups}
          EOF
      '';
    };
  };
}
