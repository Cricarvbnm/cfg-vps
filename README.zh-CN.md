# cfg-vps

[English](README.md) | [简体中文](README.zh-CN.md)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/Cricarvbnm/cfg-vps/actions/workflows/ci.yml/badge.svg)](https://github.com/Cricarvbnm/cfg-vps/actions/workflows/ci.yml)
[![Nix Flake](https://img.shields.io/badge/Nix-Flake-5277C3?logo=nixos&logoColor=white)](flake.nix)

基于 **Nix Flake**、**system-manager** 与 **sops-nix** 的声明式 VPS 服务配置（支持 `x86_64-linux` 与 `aarch64-linux`），无需将宿主机重装为 NixOS。

## 架构总览

```mermaid
flowchart LR
    Secrets[("sops-nix (secrets/)")] --> VPS
    subgraph VPS ["VPS (system-manager)"]
        Caddy["Caddy (泛域名 HTTPS)"]
        Caddy --> Auth["Pocket ID + Tinyauth"]
        Caddy --> FRP["frps"]
        Caddy --> Mihomo["Mihomo"]
    end
```

## 模块概览

- **Caddy**（`vps/caddy.nix`、`modules/caddy-wildcard.nix`）：泛域名 HTTPS 入口，使用 DuckDNS DNS-01 签发证书并提供声明式子域路由。
- **Auth**（`vps/auth.nix`）：Pocket ID（OIDC）与 Tinyauth forward-auth，用于保护内部 Web 端点。
- **frp**（`vps/frp.nix`）：反向隧道服务端，管理面板接入 Tinyauth，隐藏隧道子域经 Caddy 反代。
- **Mihomo**（`vps/mihomo.nix/`）：通过 `LoadCredential` 复用 Caddy 的 TLS 证书，并托管 `/srv/mihomo` 订阅文件。

## 目录结构

```text
.
├── .github/workflows/ci.yml   # 格式、shellcheck、flake check 与构建 CI
├── .sops.yaml                 # sops age 公钥配置
├── flake.nix                  # systemConfigs、systemModules、devShells、formatter
├── modules/
│   └── caddy-wildcard.nix     # 可复用的 Caddy 泛域名模块
├── vps/
│   ├── default.nix            # 宿主入口与共享 sops 配置
│   ├── caddy.nix              # Caddy、DuckDNS DNS-01 与证书软链
│   ├── auth.nix               # Pocket ID 与 Tinyauth
│   ├── frp.nix                # frps 与隧道反代路由
│   └── mihomo.nix/
│       ├── default.nix        # Mihomo 服务、LoadCredential 证书与续签定时器
│       ├── client.nix         # 订阅部署与 Caddy 路由
│       ├── cert-watch.sh      # 每日证书变更检查
│       └── deploy-client.sh   # /srv/mihomo 暂存与替换脚本
├── secrets/                   # sops + age 加密密钥
├── shell.nix                  # 开发环境（system-manager、sops、age）
└── LICENSE                    # MIT 许可证
```

## 复用 `caddy-wildcard` 模块

`modules/caddy-wildcard.nix` 不依赖 `sops-nix`，导出为 `systemModules.caddy-wildcard`：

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
              domain = "{$DOMAIN}"; # 或直接填写域名字符串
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

未匹配的 `*.<domain>` 子域请求会被直接 `abort`。

## 快速开始

1. **前置条件**：
   - 安装了 Nix 并启用 `flakes` 与 `nix-command` 的 Linux 主机（`x86_64-linux` 或 `aarch64-linux`）。
   - 将 `age` 私钥放在 `/etc/sops/age/keys.txt`。
2. **替换密钥**：
   - 更新 [.sops.yaml](.sops.yaml) 中的 `age` 公钥。
   - 使用 `sops` 重新加密 `secrets/secrets.yaml`：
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
         # 用于 /srv/mihomo 订阅路由的 Caddyfile 片段
     ```
   - 准备 sops 加密的 `secrets/cfg-mihomo/server.yaml`（YAML 中加密键 `data`）和 `secrets/cfg-mihomo/client.tar.gz`（`binary` 格式）；若不使用 Mihomo，可从 [vps/default.nix](vps/default.nix) 移除 `./mihomo.nix`。
3. **应用配置**：
   ```bash
   nix develop
   sudo system-manager switch --flake .
   ```

## 常用命令

```bash
nix develop
nix build .#systemConfigs.default --no-link
nix flake check
nix fmt
sops secrets/secrets.yaml
```

## 许可证

[MIT](LICENSE)
