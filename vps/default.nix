{ ... }:
{
  imports = [
    ./caddy.nix
    ./auth.nix
    ./frp.nix
    ./mihomo.nix
  ];

  sops = {
    age.keyFile = "/etc/sops/age/keys.txt";
    defaultSopsFile = ../secrets/secrets.yaml;
    defaultSopsFormat = "yaml";
    secrets.domain = { };
  };
}
