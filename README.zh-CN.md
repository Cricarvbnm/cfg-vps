# cfg-vps

[English](README.md) | [简体中文](README.zh-CN.md)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/Cricarvbnm/cfg-vps/actions/workflows/ci.yml/badge.svg)](https://github.com/Cricarvbnm/cfg-vps/actions/workflows/ci.yml)
[![Nix Flake](https://img.shields.io/badge/Nix-Flake-5277C3?logo=nixos&logoColor=white)](flake.nix)

基于 **Nix Flake**、**system-manager** 与 **sops-nix** 的声明式 VPS 服务配置仓库，支持 `x86_64-linux` 与 `aarch64-linux`。

无需将 VPS 重装为 NixOS，即可在现有 Linux 发行版上通过 `system-manager` 可复现地管理 systemd 服务、系统用户与加密密钥，并支持版本回滚。

## 设计亮点

- **优先复用上游 NixOS 模块**：通过 `nixosModulesPath` 直接引入 `services.caddy`、`services.pocket-id`、`services.tinyauth` 与 `services.frp`，减少手写 systemd unit。
- **Git 与 `/nix/store` 零明文敏感信息**：基础域名、DuckDNS Token、OIDC 凭据、`frp` 令牌、隐藏隧道子域及订阅路由均保存在 `secrets/` 加密文件中，运行时经 `sops.templates`、`EnvironmentFile` 与 Caddy `{$ENV}` 占位符注入。
- **最小权限 Mihomo 与证书共享**：`mihomo` 以非特权用户运行，仅授予 `CAP_NET_BIND_SERVICE`（用于绑定 `UDP 443`）；通过 systemd `LoadCredential` 读取 Caddy 签发的 Let's Encrypt 根证书，由 `mihomo-cert-watch.timer` 每日比对哈希自动平滑重启，并将订阅包原子部署到 `/srv/mihomo`。
- **可独立复用的模块导出**：对外导出不依赖 `sops-nix` 的 `systemModules.caddy-wildcard`，其他 `system-manager` flake 可直接引用。

## 架构总览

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

## 服务、端口与路由

### 公网端口

| 协议 / 端口 | 服务 | 监听地址 | 说明 |
| :--- | :--- | :--- | :--- |
| `TCP 80` | Caddy | 默认 | 自动将 HTTP 重定向至 HTTPS |
| `TCP 443` | Caddy | 默认 | 主 HTTPS 入口（`protocols h1 h2`，禁用 HTTP/3 以让出 `UDP 443`） |
| `UDP 443` | Mihomo | 由 `server.yaml` 定义 | 非特权进程通过 `CAP_NET_BIND_SERVICE` 绑定 |
| `TCP 8443` | Caddy | 默认 | 历史订阅地址兼容入口 |
| `TCP 20000` | `frps`（`frp.service`） | `::` | 控制与隧道端口（`proxyBindAddr = "127.0.0.1"`） |
| 代理端口 | Mihomo | 定义于加密的 `secrets/cfg-mihomo/server.yaml` | 由外部配置仓库维护的加密产物 |

### 泛域名子域路由（`*.example.com`，经 `TCP 443`）

所有真实域名与私有隧道子域均在运行时由 `secrets/secrets.yaml` 注入。

| 域名 | 上游目标 | 认证方式 | 说明 |
| :--- | :--- | :--- | :--- |
| `id.example.com` | `127.0.0.1:1411` | Pocket ID | OIDC 身份提供方（`ALLOW_USER_SIGNUPS = "disabled"`） |
| `auth.example.com` | `127.0.0.1:3000` | Tinyauth | Forward-Auth 网关（通过 Pocket ID 完成 OIDC 登录） |
| `whoami.example.com` | Caddy 直接响应 | Tinyauth Forward-Auth | 返回 `Remote-User`、`Remote-Email` 与 `Remote-Groups` |
| `frp.example.com` | `127.0.0.1:7400` | Tinyauth Forward-Auth | `frps` 管理面板（仅监听回环） |
| `<tunnel-1>.example.com`（`{$FRP_TUNNEL_1_SUB}`） | `127.0.0.1:47645` | 上游服务自身 | 隐藏子域；启用 `flush_interval -1` 适配 SSE/流式响应 |
| `<tunnel-2>.example.com`（`{$FRP_TUNNEL_2_SUB}`） | `127.0.0.1:47821` | 上游服务自身 | 隐藏子域；启用 `flush_interval -1` 适配 SSE/流式响应 |
| `mihomo.example.com` | `127.0.0.1:9090` | Mihomo Bearer secret | 供外部客户端直连的 HTTPS/WebSocket 控制端点 |
| `sub.example.com` / `example.com`（`:443`、`:8443`） | `/srv/mihomo` | 加密的 `mihomo/caddy_routes` | 订阅归档原子部署 |

## 目录结构

```text
.
├── .github/workflows/ci.yml   # 格式、shellcheck、flake check 与构建 CI
├── .sops.yaml                 # sops age 公钥配置
├── flake.nix                  # systemConfigs、systemModules、devShells、formatter
├── modules/
│   └── caddy-wildcard.nix     # 零 sops 依赖的可复用 Caddy 泛域名模块
├── vps/
│   ├── default.nix            # 宿主入口与全局 sops 配置
│   ├── caddy.nix              # 上游 Caddy + DuckDNS DNS-01 + 根证书软链导出
│   ├── auth.nix               # Pocket ID + Tinyauth Forward-Auth 认证栈
│   ├── frp.nix                # 上游 frps + 隐藏隧道子域路由
│   └── mihomo.nix/
│       ├── default.nix        # 非特权 Mihomo + LoadCredential + 证书巡检定时器
│       ├── client.nix         # 订阅包原子部署 + Caddy 路由挂载
│       ├── cert-watch.sh      # 每日检查 root.crt SHA-256 变更并重启
│       └── deploy-client.sh   # /srv/mihomo 暂存与原子替换脚本
├── secrets/                   # sops + age 加密的配置与 Mihomo 产物
├── shell.nix                  # 开发环境（system-manager、sops、age）
└── LICENSE                    # MIT 许可证
```

## 独立复用 `caddy-wildcard` 模块

`modules/caddy-wildcard.nix` 不依赖 `sops-nix`，已通过 `systemModules.caddy-wildcard` 导出：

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

未匹配任何路由的 `*.<domain>` 请求将被直接 `abort`。

## 快速开始 / 适配你自己的 VPS

1. **前置条件**：
   - 已安装 Nix 并启用 `flakes` 与 `nix-command` 的 Linux 主机（`x86_64-linux` 或 `aarch64-linux`）。
   - 将你的 `age` 私钥放置于 `/etc/sops/age/keys.txt`。
2. **替换密钥并重新加密**：
   - 将 [.sops.yaml](.sops.yaml) 中的 `age` 公钥替换为你的公钥。
   - 按以下结构使用 `sops` 重新加密 `secrets/secrets.yaml`：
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
         # 用于 /srv/mihomo 订阅分发的 Caddyfile 片段
     ```
   - 准备你自己用 sops 加密的 `secrets/cfg-mihomo/server.yaml`（包含加密字段 `data`）和 `secrets/cfg-mihomo/client.tar.gz`（sops `binary` 格式）；若不使用 Mihomo，可在 [vps/default.nix](vps/default.nix) 中移除 `./mihomo.nix`。
3. **应用配置**：
   ```bash
   nix develop
   sudo system-manager switch --flake .
   ```

## 常用命令

```bash
# 进入开发 Shell（包含 system-manager、sops、age）
nix develop

# 构建配置但不激活
nix build .#systemConfigs.default --no-link

# 校验 flake 与格式化
nix flake check
nix fmt

# 编辑加密密钥
sops secrets/secrets.yaml
```

## 许可证

本项目基于 [MIT 许可证](LICENSE) 开源。
