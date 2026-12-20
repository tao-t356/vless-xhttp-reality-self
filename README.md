# vless-xhttp-reality-self

基于统一 **`sing-box`** 核心的多协议 Linux VPS 一键部署与维护工具箱（Debian / Ubuntu，原生支持 **`amd64` / `arm64` / `armv7`**）。

> **说明**：项目名称因历史原因保留 `vless-xhttp-reality-self`，但实际服务端核心已统一升级为 **`sing-box`**（支持 VLESS+TCP+REALITY / Vision、Hysteria2、AnyTLS、Shadowsocks-2022、Cloudflare Argo Tunnel、SOCKS5、VLESS+SOCKS5 链式代理及 L2TP/IPsec）。

## 一键安装（通过 GitHub Releases 自动校验 SHA-256）

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/tao-t356/vless-xhttp-reality-self/main/install.sh)
```

常用参数与环境变量：

```bash
# 仅安装/升级工具箱，不进入交互菜单（适合自动化部署）
bash <(curl -fsSL https://raw.githubusercontent.com/tao-t356/vless-xhttp-reality-self/main/install.sh) --no-menu

# 固定安装指定版本（从 GitHub Releases 下载并校验 SHA-256）
VERSION=v0.24.1 bash <(curl -fsSL https://raw.githubusercontent.com/tao-t356/vless-xhttp-reality-self/main/install.sh)

# 命令行直接扫描测试 REALITY SNI（严格验证 TLS 1.3 + H2，按延迟排序）
vless-xhttp-reality-self --scan-sni

# 域名安装默认自动拉取 SagerNet/sing-box 最新稳定版（附带 GitHub API SHA-256 校验与内置安全回退）
# 如需锁定特定 sing-box 版本，可在运行菜单或升级前设置：
SING_BOX_VERSION=1.14.10 vless-xhttp-reality-self

# 命令行直接升级 sing-box 内核到最新稳定版（替换前先执行 sing-box check，失败自动回滚）
vless-xhttp-reality-self --upgrade-sing-box
```

## 核心特性（v0.24.1）

- **REALITY SNI 并发测速优选（菜单 3 / 菜单 14 / `--scan-sni`）**：
  - 内置 39 个大陆正常可访、非 Cloudflare、已验证 **TLS 1.3 + HTTP/2 (`h2`)** 的 REALITY 候选域名（包含 `www.amd.com` 与大量冷门半导体/硬件/工业/工程软件/学术/物流跨国企业站）。
  - 菜单 3 一键免域名安装支持自动扫描选用最低延迟 SNI、展示前 10 名手动挑选或实时校验自定义域名；支持通过 `VXR_REALITY_SNI_CANDIDATES` 覆盖候选池。

- **最新稳定版 `sing-box` 动态拉取 + 安全升级**：
  - 菜单 1（域名多协议安装）和菜单 3（免域名 VLESS+REALITY+Vision）自动查询并校验 `SagerNet/sing-box` 最新稳定版（使用 GitHub Releases API 提供的官方 SHA-256 摘要校验，离线/限流时自动安全回退到已验证版本 `1.14.10`）。
  - 菜单 18 / `--upgrade-sing-box` 支持原地升级 `sing-box` 内核，替换前自动对现有配置运行 `sing-box check`，服务未保持 `active` 时自动回滚旧二进制。
- **多架构支持**：原生支持 `linux/amd64`、`linux/arm64`（Oracle ARM / AWS Graviton / Hetzner CAX）与 `linux/armv7`。
- **原生 Cloudflare Argo 隧道（Quick + Fixed Named Tunnel）**：
  - 支持免账号 Quick Tunnel，并原生支持绑定自有域名的 **Fixed / Named Tunnel**（通过 systemd `LoadCredential` 安全传递 Tunnel Token，明文 Token 不落盘 `install.env`，不出现在进程参数中）。
  - 菜单 17 支持设置优选边缘域名 / IPv4 / IPv6、测速自动优选、SNI/Host 模式以及随时切换 Quick / Fixed 模式。
- **智能多端订阅服务**：
  - 内置非阻塞多线程 TLS 1.2+ 订阅服务（密钥路径通过只读文件加载，不在 `ps` 命令行暴露）。
  - 按客户端自动区分返回 `clash-compatible.yaml`（兼容 Stash / Clash Verge，不含 AnyTLS）、`clash.yaml`（mihomo 全协议，含 AnyTLS / Hysteria2 端口跳跃）、`clash-stable.yaml`（Argo 备用）与 Base64 / Raw URI。
- **独立服务与网络工具**：
  - **L2TP/IPsec**（菜单 12）：已移除过时且不安全的 PPTP；启用 UDP 1701 IPsec 策略保护（`--pol ipsec ACCEPT` / `--pol none DROP`）、TCP MSS 钳制、现代化 IKE/ESP 提案与随机初始凭证。
  - **独立认证 SOCKS5**（菜单 13）：独立低权 `sing-box` 实例，支持双栈监听、随机初始凭证与私网 SSRF 拦截。
  - **VLESS + Reality + Vision SK5 链式代理**（菜单 14）：支持直连与认证/无认证 SOCKS5 落地、IPv6 与防火墙端口生命周期管理。
- **安全加固**：
  - 全部状态文件改为白名单 KV 安全解析（移除不安全的 `source`）。
  - `acme.sh` 升级至 `3.1.8`（修复 CA 注入漏洞），续签保留私钥最小权限 `0640 root:vless-xhttp-reality-self-sub`。
  - `sing-box` 配置内置 `dns`、`route.default_domain_resolver` 与 `ip_is_private` 拒绝规则（防止回环/云元数据 SSRF）。
  - 出口池守护进程修复保留路由表冲突（改用 `1000..2499`）、OpenVPN 配置净化器、隧道内绑定 DNS 解析（消除宿主机 DNS 泄漏）与 `selectors` 并发转发。

## 仓库结构

- [`install.sh`](install.sh)：多架构在线引导脚本（从 GitHub Releases 下载并校验 SHA-256）。
- [`scripts/install.sh`](scripts/install.sh)：核心安装与交互式维护工具箱。
- [`scripts/vpngate_top20.py`](scripts/vpngate_top20.py)：智能出口池与隔离策略路由守护进程。
- [`tools/package_release.py`](tools/package_release.py)：可复现多架构发布打包脚本（输出 `amd64`/`arm64`/`armv7` 压缩包、独立脚本及 `SHA256SUMS`）。
- [`.github/workflows/ci.yml`](.github/workflows/ci.yml) 与 [`.github/workflows/release.yml`](.github/workflows/release.yml)：CI 检查与打 Tag（`vX.Y.Z`）自动发布到 GitHub Releases。
- [`examples/client-sing-box.json`](examples/client-sing-box.json)：`sing-box` VLESS+REALITY 客户端示例。

## 本地测试与打包

需要 Python 3.12+ 与 Bash（Windows 下可使用 Git Bash 并设置 `BASH_UNDER_TEST`）：

```bash
bash -n install.sh scripts/install.sh tests/bootstrap_smoke.sh
python3 -m unittest discover -s tests -v
python3 tools/package_release.py
bash tests/bootstrap_smoke.sh
```
