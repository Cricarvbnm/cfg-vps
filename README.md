# cfg-vps

[English](README.md) | [简体中文](README.zh-CN.md)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/Cricarvbnm/cfg-vps/actions/workflows/ci.yml/badge.svg)](https://github.com/Cricarvbnm/cfg-vps/actions/workflows/ci.yml)
[![Nix Flake](https://img.shields.io/badge/Nix-Flake-5277C3?logo=nixos&logoColor=white)](flake.nix)

Declarative VPS service stack for standard Linux (`x86_64-linux` / `aarch64-linux`) managed with **Nix Flake**, **system-manager**, and **sops-nix**, without reinstalling the host as NixOS.

## Architecture

```mermaid
flowchart LR
    Secrets[("sops-nix (secrets/)")] --> VPS
    subgraph VPS ["VPS (system-manager)"]
        Caddy["Caddy (Wildcard HTTPS)"]
        Caddy --> Auth["Pocket ID + Tinyauth"]
        Caddy --> FRP["frps"]
        Caddy --> Mihomo["Mihomo"]
    end
```

## Modules

- **Caddy** (`vps/caddy.nix`, `modules/caddy-wildcard.nix`): Wildcard HTTPS ingress with DuckDNS DNS-01 TLS and declarative subdomain routing.
- **Auth** (`vps/auth.nix/`): Pocket ID (OIDC) and Tinyauth forward-auth for internal web endpoints.
- **frp** (`vps/frp.nix`): Reverse tunnel server with its dashboard behind Tinyauth and hidden tunnel routes proxied by Caddy.
- **Mihomo** (`vps/mihomo.nix/`): Proxy service sharing Caddy's TLS certificates via `LoadCredential`, plus `/srv/mihomo` subscription hosting.

## Repository Layout

```text
.
├── .github/workflows/ci.yml   # Format, shellcheck, flake check, and build CI
├── .sops.yaml                 # sops age recipient configuration
├── flake.nix                  # systemConfigs, systemModules, devShells, formatter
├── modules/
│   └── caddy-wildcard.nix     # Reusable Caddy wildcard virtual host module
├── vps/
│   ├── default.nix            # Host entry point and shared sops config
│   ├── caddy.nix              # Caddy, DuckDNS DNS-01, and cert symlinks
│   ├── auth.nix/
│   │   ├── default.nix        # Auth module entry point
│   │   ├── pocket-id.nix      # Pocket ID OIDC provider
│   │   └── tinyauth.nix       # Tinyauth forward-auth and Caddy routes
│   ├── frp.nix                # frps and tunnel reverse-proxy routes
│   └── mihomo.nix/
│       ├── default.nix        # Mihomo service and LoadCredential certs
│       ├── cert-watch.nix     # Daily certificate renewal service and timer
│       ├── cert-watch.sh      # Daily certificate renewal check
│       ├── client.nix         # Subscription deployment and Caddy routes
│       └── deploy-client.sh   # Staging and swap script for /srv/mihomo
├── secrets/                   # sops + age encrypted secrets
├── shell.nix                  # Dev shell (system-manager, sops, age, nixfmt, shellcheck, deadnix, statix)
└── LICENSE                    # MIT License
```

## Reusing `caddy-wildcard`

`modules/caddy-wildcard.nix` does not depend on `sops-nix` and is exported as `systemModules.caddy-wildcard`:

```nix
{
  inputs = {
    cfg-vps.url = "github:Cricarvbnm/cfg-vps";
  };

  outputs = { system-manager, cfg-vps, ... }: {
    systemConfigs.default = system-manager.lib.makeSystemConfig {
      modules = [
        cfg-vps.systemModules.caddy-wildcard
        {
          services.caddy = {
            enable = true;
            wildcard = {
              domain = "{$DOMAIN}"; # or a literal domain string
              routes = {
                app = "reverse_proxy 127.0.0.1:8080";
                "{$HIDDEN_SUB}" = "reverse_proxy 127.0.0.1:9000";
              };
            };
          };
        }
      ];
    };
  };
}
```

Unmatched subdomains under `*.<domain>` are closed with `abort`.

## Quick Start

1. **Prerequisites**:
   - Linux host (`x86_64-linux` or `aarch64-linux`) with Nix (`flakes` and `nix-command` enabled).
   - An `age` private key at `/etc/sops/age/keys.txt`.
2. **Replace keys and secrets**:
   - Update the `age` public key in [.sops.yaml](.sops.yaml).
   - Re-encrypt [secrets/secrets.yaml](secrets/secrets.yaml) with your own values (YAML keys remain readable in the file).
   - Replace [secrets/cfg-mihomo/server.yaml](secrets/cfg-mihomo/server.yaml) and [secrets/cfg-mihomo/client.tar.gz](secrets/cfg-mihomo/client.tar.gz), or remove `./mihomo.nix` from [vps/default.nix](vps/default.nix).
3. **Apply**:
   ```bash
   nix develop
   sudo system-manager switch --flake .
   ```

## Common Commands

```bash
nix develop
nix build .#systemConfigs.default --no-link
nix flake check
nix fmt
sops secrets/secrets.yaml
```

## License

[MIT](LICENSE)
