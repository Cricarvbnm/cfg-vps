{
  config,
  lib,
  nixosModulesPath,
  ...
}:
{
  imports = [
    (nixosModulesPath + "/services/security/pocket-id.nix")
  ];

  sops.secrets."pocket_id/encryption_key" = { };

  sops.templates."pocket-id.env" = {
    content = ''
      APP_URL=https://id.${config.sops.placeholder.domain}
      ENCRYPTION_KEY=${config.sops.placeholder."pocket_id/encryption_key"}
    '';
    owner = config.services.pocket-id.user;
    group = config.services.pocket-id.group;
    mode = "0400";
    restartUnits = [ "pocket-id.service" ];
  };

  services.pocket-id = {
    enable = true;
    settings = {
      HOST = "127.0.0.1";
      TRUST_PROXY = true;
      ALLOW_USER_SIGNUPS = "disabled";
    };
  };

  systemd.services.pocket-id = rec {
    wants = [ "sops-install-secrets.service" ];
    after = wants;
    # Load after upstream settingsFile so APP_URL overrides the localhost default.
    serviceConfig.EnvironmentFile = lib.mkAfter [
      config.sops.templates."pocket-id.env".path
    ];
  };

  services.caddy.wildcard.routes.id = "reverse_proxy 127.0.0.1:1411";
}
