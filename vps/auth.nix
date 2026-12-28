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
    (nixosModulesPath + "/services/security/pocket-id.nix")
    (nixosModulesPath + "/services/security/tinyauth.nix")
  ];

  sops.secrets = {
    "pocket_id/encryption_key" = { };
    "tinyauth/pocketid_client_id" = { };
    "tinyauth/pocketid_client_secret" = { };
  };

  sops.templates."pocket-id.env" = {
    content = ''
      APP_URL=${idUrl}
      ENCRYPTION_KEY=${config.sops.placeholder."pocket_id/encryption_key"}
    '';
    owner = config.services.pocket-id.user;
    group = config.services.pocket-id.group;
    mode = "0400";
    restartUnits = [ "pocket-id.service" ];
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

  services.pocket-id = {
    enable = true;
    settings = {
      HOST = "127.0.0.1";
      TRUST_PROXY = true;
      ALLOW_USER_SIGNUPS = "disabled";
    };
  };

  systemd.services.pocket-id = {
    wants = [ "sops-install-secrets.service" ];
    after = [ "sops-install-secrets.service" ];
    # Upstream appends settingsFile after environmentFile, so its default
    # APP_URL=http://localhost would override APP_URL unless loaded last.
    serviceConfig.EnvironmentFile = lib.mkAfter [
      config.sops.templates."pocket-id.env".path
    ];
  };

  services.tinyauth = {
    enable = true;
    settings = {
      SERVER_ADDRESS = "127.0.0.1";
      # Upstream requires APPURL; leave it empty here to avoid leaking the
      # domain into /nix/store. tinyauth.env overrides it at runtime.
      APPURL = "";
      AUTH_TRUSTEDPROXIES = "127.0.0.1/32,::1/128";
      OAUTH_PROVIDERS_POCKETID_SCOPES = "openid email profile groups";
      OAUTH_AUTOREDIRECT = "pocketid";
    };
  };

  systemd.services.tinyauth = {
    wants = [
      "sops-install-secrets.service"
      "pocket-id.service"
    ];
    after = [
      "sops-install-secrets.service"
      "pocket-id.service"
    ];
    # Load rendered secrets after upstream settingsFile so TINYAUTH_APPURL
    # overrides the empty placeholder defined above.
    serviceConfig.EnvironmentFile = lib.mkAfter [
      config.sops.templates."tinyauth.env".path
    ];
  };

  services.caddy.extraConfig = ''
    (tinyauth_forwarder) {
      forward_auth 127.0.0.1:3000 {
        uri /api/auth/caddy
        copy_headers Remote-User Remote-Groups Remote-Email Remote-Name
      }
    }
  '';

  services.caddy.wildcard.routes = {
    id = "reverse_proxy 127.0.0.1:1411";
    auth = "reverse_proxy 127.0.0.1:3000";
    whoami = ''
      import tinyauth_forwarder
      respond "user={http.request.header.Remote-User} email={http.request.header.Remote-Email} groups={http.request.header.Remote-Groups}
      " 200
    '';
  };
}
