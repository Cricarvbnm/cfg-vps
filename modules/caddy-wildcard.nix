{ config, lib, ... }:
let
  cfg = config.services.caddy.wildcard;
  renderRoute =
    i:
    { name, value }:
    ''
      @r${toString i} host ${name}.${cfg.domain}
      handle @r${toString i} {
        ${value}
      }
    '';
in
{
  options.services.caddy.wildcard = {
    domain = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Base domain for the `*.<domain>` wildcard virtual host.";
    };

    routes = lib.mkOption {
      type = lib.types.attrsOf lib.types.lines;
      default = { };
      description = "Subdomain label (or Caddy `{$ENV}` placeholder) to Caddyfile directives.";
    };
  };

  config = lib.mkIf (config.services.caddy.enable && cfg.domain != null) {
    services.caddy.virtualHosts."*.${cfg.domain}" = {
      logFormat = lib.mkDefault null;
      extraConfig = ''
        ${lib.concatStringsSep "\n" (lib.imap0 renderRoute (lib.attrsToList cfg.routes))}
        handle {
          abort
        }
      '';
    };
  };
}
