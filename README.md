# cfg-vps

[English](README.md) | [简体中文](README.zh-CN.md)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/Cricarvbnm/cfg-vps/actions/workflows/ci.yml/badge.svg)](https://github.com/Cricarvbnm/cfg-vps/actions/workflows/ci.yml)
[![Nix Flake](https://img.shields.io/badge/Nix-Flake-5277C3?logo=nixos&logoColor=white)](flake.nix)

Declarative VPS service stack for standard Linux (`x86_64-linux` / `aarch64-linux`) built with **Nix Flake**, **system-manager**, and **sops-nix**.

Instead of reinstalling the VPS with NixOS, `system-manager` manages systemd units, system users, and encrypted secrets reproducibly with rollbacks on top of the existing Linux distribution.

## Design Highlights

- **Upstream NixOS modules first**: Reuses `services.caddy`, `services.pocket-id`, `services.tinyauth`, and `services.frp` directly via `nixosModulesPath` rather than hand-writing systemd units where upstream modules exist.
- **No plaintext secrets or domains in Git or `/nix/store`**: Base domains, DuckDNS tokens, OIDC credentials, `frp` tokens, private tunnel subdomains, and subscription routes are stored encrypted in `secrets/` and injected at runtime via `sops.templates`, `EnvironmentFile`, and Caddy `{$ENV}` placeholders.
- **Least-privilege Mihomo + certificate sharing**: Runs `mihomo` as a dedicated unprivileged user with `CAP_NET_BIND_SERVICE` (for `UDP 443`), consumes Caddy's Let's Encrypt root certificate via systemd `LoadCredential`, checks for renewal daily via `mihomo-cert-watch.timer`, and deploys subscription archives atomically to `/srv/mihomo`.
- **Reusable module export**: Exposes `systemModules.caddy-wildcard` with zero `sops-nix` dependency so external `system-manager` flakes can import it directly.

## Architecture

```mermaid
flowchart LR
    FLAKE["flake.nix (vps/ + modules/)"] --> SM["system-manager"]
    SOPS["sops-nix (secrets/*)"] --> SM
    MOD["modules/caddy-wildcard.nix"] --> CADDY
    SM --> CADDY["caddy.service (TCP 80/443/8443)"]
    SM --> PID["pocket-id.service (127.0.0.1:1411)"]
    SM --> TA["tinyauth.service (127.0.0.1:3000)"]
    SM --> FRP["frp.service (TCP 20000, UI 127.0.0.1:7400)"]
    SM --> MIHOMO["mihomo.service (UDP 443, API 127.0.0.1:9090)"]
    SM --> MCLIENT["mihomo-client.service (/srv/mihomo)"]
    SM --> MWATCH["mihomo-cert-watch.timer (daily cert check)"]
    CADDY --> PID
    CADDY --> TA
    CADDY --> FRP
    CADDY --> MIHOMO
    CADDY --> MCLIENT
```

## Services, Ports & Routes

### Public Ports

| Protocol / Port | Service | Listen Address | Notes |
| :--- | :--- | :--- | :--- |
| `TCP 80` | Caddy | Default | Automatic HTTP to HTTPS redirect |
| `TCP 443` | Caddy | Default | Primary HTTPS ingress (`protocols h1 h2`, HTTP/3 disabled to keep `UDP 443` free) |
| `UDP 443` | Mihomo | Defined in `server.yaml` | Bound unprivileged via `CAP_NET_BIND_SERVICE` |
| `TCP 8443` | Caddy | Default | Legacy subscription endpoint compatibility |
| `TCP 20000` | `frps` (`frp.service`) | `::` | Control/tunnel port (`proxyBindAddr = "127.0.0.1"`) |
| Proxy ports | Mihomo | Defined in encrypted `secrets/cfg-mihomo/server.yaml` | Opaque config managed outside this repository |

### Wildcard Subdomains (`*.example.com` on `TCP 443`)

All actual domain names and private tunnel subdomain labels are injected at runtime from `secrets/secrets.yaml`.

| Hostname | Upstream / Target | Auth | Notes |
| :--- | :--- | :--- | :--- |
| `id.example.com` | `127.0.0.1:1411` | Pocket ID | OIDC identity provider (`ALLOW_USER_SIGNUPS = "disabled"`) |
| `auth.example.com` | `127.0.0.1:3000` | Tinyauth | Forward-auth gateway (OIDC via Pocket ID) |
| `whoami.example.com` | Inline Caddy response | Tinyauth forward-auth | Displays `Remote-User`, `Remote-Email`, and `Remote-Groups` |
| `frp.example.com` | `127.0.0.1:7400` | Tinyauth forward-auth | `frps` dashboard (loopback only) |
| `<tunnel-1>.example.com` (`{$FRP_TUNNEL_1_SUB}`) | `127.0.0.1:47645` | Upstream | Hidden subdomain; `flush_interval -1` for SSE/streaming |
| `<tunnel-2>.example.com` (`{$FRP_TUNNEL_2_SUB}`) | `127.0.0.1:47821` | Upstream | Hidden subdomain; `flush_interval -1` for SSE/streaming |
| `mihomo.example.com` | `127.0.0.1:9090` | Mihomo Bearer secret | Direct HTTPS/WebSocket controller endpoint for external clients |
| `sub.example.com` / `example.com` (`:443`, `:8443`) | `/srv/mihomo` | Encrypted `mihomo/caddy_routes` | Atomic subscription archive deployment |

## Repository Layout

```text
.
├── .github/workflows/ci.yml   # Format, shellcheck, flake check, and build CI
├── .sops.yaml                 # sops age recipient configuration
├── flake.nix                  # systemConfigs, systemModules, devShells, formatter
├── modules/
│   └── caddy-wildcard.nix     # Standalone reusable Caddy wildcard virtual host module
├── vps/
│   ├── default.nix            # Host entry point and shared sops config
│   ├── caddy.nix              # Upstream Caddy + DuckDNS DNS-01 + root cert symlinks
│   ├── auth.nix               # Pocket ID + Tinyauth forward-auth stack
│   ├── frp.nix                # Upstream frps + hidden tunnel routes
│   └── mihomo.nix/
│       ├── default.nix        # Unprivileged Mihomo + LoadCredential + cert-watch timer
│       ├── client.nix         # Atomic subscription archive deployment + Caddy routes
│       ├── cert-watch.sh      # Daily root.crt SHA-256 renewal check
│       └── deploy-client.sh   # Staging/swap script for /srv/mihomo
├── secrets/                   # sops + age encrypted secrets and opaque Mihomo artifacts
├── shell.nix                  # Dev shell (system-manager, sops, age)
└── LICENSE                    # MIT License
```

## Reusing `caddy-wildcard`

`modules/caddy-wildcard.nix` has no dependency on `sops-nix` and is exported via `systemModules.caddy-wildcard`:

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

Unmatched subdomains under `*.<domain>` are terminated with `abort`.

## Quick Start / Adapting for Your VPS

1. **Prerequisites**:
   - Linux host (`x86_64-linux` or `aarch64-linux`) with Nix (`flakes` and `nix-command` enabled).
   - Your `age` private key installed at `/etc/sops/age/keys.txt`.
2. **Replace key material and secrets**:
   - Update the `age` public key in [.sops.yaml](.sops.yaml) with your own.
   - Re-encrypt `secrets/secrets.yaml` using `sops` with the following structure:
     ```yaml
     domain: example.com
     caddy:
       duckdns_token: "<duckdns-token>"
     pocket_id:
       encryption_key: "<random-encryption-key>"
     tinyauth:
       pocketid_client_id: "<oidc-client-id>"
       pocketid_client_secret: "<oidc-client-secret>"
     frp:
       auth_token: "<random-frp-token>"
       tunnel_1_subdomain: "<hidden-subdomain-1>"
       tunnel_2_subdomain: "<hidden-subdomain-2>"
     mihomo:
       caddy_routes: |
         # Caddyfile directives for /srv/mihomo subscription routes
     ```
   - Provide your own sops-encrypted `secrets/cfg-mihomo/server.yaml` (YAML with encrypted key `data`) and `secrets/cfg-mihomo/client.tar.gz` (sops binary format), or remove `./mihomo.nix` from [vps/default.nix](vps/default.nix) if you do not run Mihomo.
3. **Apply configuration**:
   ```bash
   nix develop
   sudo system-manager switch --flake .
   ```

## Common Commands

```bash
# Enter development shell (provides system-manager, sops, age)
nix develop

# Build the system-manager profile without activating
nix build .#systemConfigs.default --no-link

# Check flake outputs and format
nix flake check
nix fmt

# Edit encrypted secrets
sops secrets/secrets.yaml
```

## License

Licensed under the [MIT License](LICENSE).
