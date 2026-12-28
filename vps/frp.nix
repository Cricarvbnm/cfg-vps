{
  config,
  nixosModulesPath,
  ...
}:
{
  imports = [
    (nixosModulesPath + "/services/networking/frp.nix")
  ];

  sops.secrets = {
    "frp/auth_token" = { };
    "frp/tunnel_1_subdomain" = { };
    "frp/tunnel_2_subdomain" = { };
  };

  sops.templates = {
    # Upstream frp.nix runs with DynamicUser = true; systemd reads EnvironmentFile
    # as root before dropping privileges, so no static frps user is needed.
    "frps.env" = {
      content = ''
        FRP_AUTH_TOKEN=${config.sops.placeholder."frp/auth_token"}
      '';
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [ "frp.service" ];
    };

    "caddy-frp.env" = {
      content = ''
        FRP_TUNNEL_1_SUB=${config.sops.placeholder."frp/tunnel_1_subdomain"}
        FRP_TUNNEL_2_SUB=${config.sops.placeholder."frp/tunnel_2_subdomain"}
      '';
      owner = config.services.caddy.user;
      group = config.services.caddy.group;
      mode = "0400";
      restartUnits = [ "caddy.service" ];
    };
  };

  services.frp.instances."" = {
    enable = true;
    role = "server";
    environmentFiles = [
      config.sops.templates."frps.env".path
    ];
    settings = {
      bindAddr = "::";
      # 2xxxx range is reserved for tunnel/infrastructure services.
      bindPort = 20000;
      # Keep tunneled ports on loopback; Caddy is the sole public entry point.
      proxyBindAddr = "127.0.0.1";
      auth = {
        method = "token";
        # frp natively expands Go template env lookups from EnvironmentFile.
        token = "{{ .Envs.FRP_AUTH_TOKEN }}";
      };
      webServer = {
        # Basic Auth is omitted because Caddy protects this endpoint via Tinyauth.
        addr = "127.0.0.1";
        port = 7400;
      };
    };
  };

  systemd.services.frp = {
    wants = [
      "network-online.target"
      "sops-install-secrets.service"
    ];
    after = [
      "network-online.target"
      "sops-install-secrets.service"
    ];
  };

  # Append FRP tunnel subdomain env file here to keep vps/frp.nix self-contained
  # without modifying vps/caddy.nix.
  systemd.services.caddy.serviceConfig.EnvironmentFile = [
    config.sops.templates."caddy-frp.env".path
  ];

  services.caddy.wildcard.routes = {
    frp = ''
      import tinyauth_forwarder
      reverse_proxy 127.0.0.1:7400
    '';
    "{$FRP_TUNNEL_1_SUB}" = ''
      reverse_proxy 127.0.0.1:47645 {
        # Disable response buffering for streaming/SSE backends.
        flush_interval -1
      }
    '';
    "{$FRP_TUNNEL_2_SUB}" = ''
      reverse_proxy 127.0.0.1:47821 {
        # Disable response buffering for streaming/SSE backends.
        flush_interval -1
      }
    '';
  };
}
