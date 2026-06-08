# vless-xhttp-reality-self

[![ShellCheck](https://github.com/tao-t356/vless-xhttp-reality-self/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/tao-t356/vless-xhttp-reality-self/actions/workflows/shellcheck.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](./LICENSE)

一个面向 **Debian / Ubuntu** 的 GitHub 版本菜单脚本，用于快速部署：

- VLESS
- XHTTP
- REALITY
- Hysteria2
- AnyTLS（mihomo / Clash 系）
- Argo / Cloudflare Quick Tunnel
- 智能订阅
- 偷自己域名（steal oneself）
- 本地伪装站

> 当前仓库版本 **不包含 ENC**。  
> 原因：当前 Xray 版本下，`fallbacks` 与 `decryption` 组合存在限制；后续如上游兼容性更完善，再单独补充。

## 项目特点

- 菜单式交互，适合直接上手
- 自动安装 Xray / Nginx / acme.sh / mihomo / cloudflared
- 自动申请并安装 Let's Encrypt 证书
- 自动部署本机伪装站
- 安装前自动备份旧配置
- 自动检测并迁移现有 **Nginx 443 网站** 到 `127.0.0.1:8443`
- 默认一键安装会尝试强制安装 **XanMod x64v3 / BBRv3** 内核，并自动应用 TCP/BBR 调优
- `443` 使用 REALITY
- 内部通过 `fallback -> @xhttp`，XHTTP 显式使用 `stream-one`
- 支持额外启用 **Hysteria2 / 随机高位 UDP 端口**
- Hysteria2 复用同一域名和证书
- Hysteria2 支持可选 **obfs(salamander)**
- 支持额外启用 **AnyTLS / mihomo / 随机高位 TCP 端口**
- AnyTLS 复用同一域名和证书
- AnyTLS 导出 mihomo / Clash YAML，也导出 `anytls://` URI
- 支持额外启用 **Argo / Cloudflare Tunnel / VLESS-WS**
- Argo 默认使用 `trycloudflare.com` 临时域名；也支持 Cloudflare Named Tunnel Token 固定域名
- 自动生成智能订阅 HTTPS 服务：
  - 主链接按客户端 `User-Agent` 尽量自动返回合适格式
  - 支持 Clash / mihomo / Stash YAML
  - 支持 v2rayN / V2Ray Base64
  - 支持 Raw URI 与浏览器 HTML 页面
  - 支持 `target=clash|v2rayn|raw|base64|html` 强制指定格式
- 安装时可选择：
  - 仅安装 VLESS
  - 仅安装 Hysteria2
  - 仅安装 AnyTLS
  - 仅安装 Argo
  - 任意组合安装 VLESS / Hysteria2 / AnyTLS / Argo
  - 默认回车：VLESS + Hysteria2 + AnyTLS + Argo + BBRv3
- Hysteria2 额外导出：
  - 官方客户端 YAML
  - sing-box 客户端 JSON
  - `pinSHA256`
  - 更接近 v2rayN 的兼容 URI
- Hysteria2 默认走“客户端兼容优先”导出：
  - 有效域名证书
  - `sni=你的域名`
  - `URI / YAML 默认使用 insecure=true`
  - 官方 / 高级客户端配置保留随机高位 UDP 端口范围（真端口跳跃）
  - 智能订阅里的 Clash / mihomo YAML 默认使用单端口兼容模式
  - 适合严格证书校验
  - 额外输出 `No Hop / v2rayN Import` 兼容链接
- Hysteria2 服务端默认补充：
  - `masquerade`
  - `quic` 窗口参数
- Hysteria2 客户端导出默认补充：
  - `fastOpen`
  - `transport.udp.hopInterval`
- AnyTLS 默认走“Clash 系兼容优先”导出：
  - mihomo 独立 systemd 服务
  - 随机高位 TCP 端口，避免占用 `443`
  - 使用有效域名证书
  - `sni=你的域名`
  - 导出完整 mihomo / Clash YAML 与标准 `anytls://密码@域名:端口/?sni=域名&insecure=0` URI
- Argo 默认走“临时隧道优先”导出，也可切换固定域名：
  - cloudflared 独立 systemd 服务
  - 本地 Xray 增加 VLESS-WS 入站
  - Cloudflare Quick Tunnel 转发到本机高位端口
  - Named Tunnel Token 模式使用你的 Cloudflare 固定域名
  - 导出 VLESS-WS-TLS URI
  - 安装 / 重装时自动优选 `quic/http2` 与 `IPv4/IPv6/auto`，用于测试 VPS 到 Cloudflare 边缘的延迟
- 自动输出简洁节点信息：
  - VLESS URL
  - Hysteria2 URL
  - AnyTLS URL
  - Argo URL
  - 智能订阅链接
  - 智能订阅二维码
- 自动生成各节点二维码 PNG，终端默认只显示智能订阅二维码
- 同域名重装优先复用现有证书，避免重复申请触发限流
- 提供重启服务与查看日志菜单
- 维护操作失败时自动回滚到最近备份
- 提供最近一次备份恢复菜单
- 支持一键重置 `UUID / path / shortId / REALITY key`、HY2 密码、AnyTLS 密码

## 架构说明

```mermaid
flowchart TD
  A["Client"] --> B["443 / VLESS + REALITY"]
  B --> C["fallback -> @xhttp"]
  C --> D["XHTTP inbound"]
  B --> E["target -> 127.0.0.1:8443"]
  E --> F["Nginx fake site"]
  G["Hysteria2 Client"] --> H["High UDP / Hysteria2"]
  I["mihomo / Clash Client"] --> J["High TCP / AnyTLS"]
  K["Cloudflare Edge"] --> L["cloudflared Tunnel"]
  L --> M["127.0.0.1 High TCP / VLESS-WS"]
  N["Clash / v2rayN / Shadowrocket"] --> O["High HTTPS / Smart Subscription"]
```

> AnyTLS 当前不和 REALITY 组合；脚本按 mihomo 支持方式使用证书 TLS，并单独监听随机高位 TCP 端口。
> Argo 默认使用 Cloudflare Quick Tunnel，`trycloudflare.com` 域名是临时域名，服务重启后可能变化。需要固定域名时，使用 Cloudflare Named Tunnel Token 模式。
> 默认安装选项 `7` 会通过 XanMod 官方源安装 `linux-xanmod-x64v3`，用于获得 XanMod 内置的 BBRv3。新内核必须重启 VPS 后才会生效；脚本会保留旧内核，并检测 CPU 是否满足 x86-64-v3，避免明显不兼容的机器硬装。

## 功能菜单

```text
1) 全新安装 / 重装
2) 重签 / 续签证书
3) 查看节点信息 / URL / 二维码
4) 查看服务状态
5) 重启服务
6) 查看日志
7) 重置参数
8) 恢复最近备份
9) 卸载
0) 退出
```

## Argo 模式

Argo 节点里显示的 `443` 是客户端连接 Cloudflare 入口端口，不占用 VPS 公网 `443`。VPS 上实际监听的是 `127.0.0.1:本地端口`，由 cloudflared 转发到本机 Xray VLESS-WS 入站。

默认不提供 Token 时，脚本使用 Cloudflare Quick Tunnel：

- 不需要 Cloudflare 账号
- 域名由 Cloudflare 分配为 `trycloudflare.com`
- 服务重启或重装后域名可能变化
- 脚本会自动优选 `quic/http2` 与 `IPv4/IPv6/auto`

需要固定域名时，先在 Cloudflare Zero Trust 创建 Named Tunnel，并把 Public Hostname 指向本机服务：

```text
Public Hostname: argo.example.com
Service: http://127.0.0.1:8888
```

然后运行脚本前带上 Token 和固定域名：

```bash
export ARGO_TOKEN='你的 Cloudflare Tunnel Token'
export ARGO_FIXED_DOMAIN='argo.example.com'
export ARGO_LOCAL_PORT=8888
bash <(curl -fsSL https://raw.githubusercontent.com/tao-t356/vless-xhttp-reality-self/main/scripts/install.sh)
```

兼容 ArgoX 常见变量名：`ARGO_AUTH` 可替代 `ARGO_TOKEN`，`ARGO_DOMAIN` 可替代 `ARGO_FIXED_DOMAIN`。

Named Tunnel Token 模式不会抓取 `trycloudflare.com`，也不会运行 Quick Tunnel 自动优选；节点和订阅会直接使用 `ARGO_FIXED_DOMAIN`。

## 智能订阅

安装完成后，菜单 `3) 查看节点信息 / URL / 二维码` 会输出类似：

```text
https://你的域名:随机高位端口/sub-随机路径
```

主链接会按客户端 `User-Agent` 尽量自动识别格式：

- Clash / mihomo / Stash：返回 YAML
- v2rayN / V2Ray 系：返回 Base64
- 浏览器：返回 HTML 页面
- 未识别客户端：默认返回 Base64

也可以手动指定格式：

```text
https://你的域名:端口/路径?target=clash
https://你的域名:端口/路径?target=v2rayn
https://你的域名:端口/路径?target=raw
https://你的域名:端口/路径?target=base64
https://你的域名:端口/路径?target=html
```

订阅服务使用独立 HTTPS 高位端口。服务器防火墙和云厂商安全组需要放行菜单里显示的 `sub_port`。

## 快速开始

### 方式一：克隆仓库后运行

```bash
git clone https://github.com/tao-t356/vless-xhttp-reality-self.git
cd vless-xhttp-reality-self
chmod +x ./scripts/install.sh
sudo ./scripts/install.sh
```

### 方式二：一行命令运行

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/tao-t356/vless-xhttp-reality-self/main/scripts/install.sh)
```

## 安装前要求

- 系统：Debian / Ubuntu
- 权限：`root`
- 域名已解析到当前服务器
- `80` 端口可用于签发证书
- 如果已有网站，当前版本优先支持 **Nginx**
- 当前更推荐在新机或测试机使用

## 脚本会写入的主要路径

```text
/usr/local/etc/xray/config.json
/etc/nginx/conf.d/vless-xhttp-reality-self.conf
/var/www/vless-xhttp-reality-self
/etc/ssl/vless-xhttp-reality-self
/etc/vless-xhttp-reality-self/install.env
/etc/vless-xhttp-reality-self/argo.env
/root/vless-xhttp-reality-self-client.json
/root/vless-xhttp-reality-self-share.txt
/root/vless-xhttp-reality-self-subscription-raw.txt
/root/vless-xhttp-reality-self-subscription-base64.txt
/root/vless-xhttp-reality-self-node-qr.png
/root/vless-xhttp-reality-self-all-subscription-raw.txt
/root/vless-xhttp-reality-self-all-subscription-base64.txt
/etc/hysteria/config.yaml
/root/vless-xhttp-reality-self-hy2-client.yaml
/root/vless-xhttp-reality-self-hy2-official-client.yaml
/root/vless-xhttp-reality-self-hy2-singbox-client.json
/root/vless-xhttp-reality-self-hy2-share.txt
/root/vless-xhttp-reality-self-hy2-subscription-raw.txt
/root/vless-xhttp-reality-self-hy2-subscription-nohop-raw.txt
/root/vless-xhttp-reality-self-hy2-subscription-base64.txt
/root/vless-xhttp-reality-self-hy2-node-qr.png
/usr/local/bin/mihomo
/etc/mihomo-anytls/config.yaml
/etc/mihomo-anytls/fullchain.cer
/etc/mihomo-anytls/private.key
/etc/systemd/system/mihomo-anytls.service
/root/vless-xhttp-reality-self-anytls-mihomo-client.yaml
/root/vless-xhttp-reality-self-anytls-share.txt
/root/vless-xhttp-reality-self-anytls-subscription-raw.txt
/root/vless-xhttp-reality-self-anytls-subscription-base64.txt
/root/vless-xhttp-reality-self-anytls-node-qr.png
/etc/vless-xhttp-reality-self/subscription/raw.txt
/etc/vless-xhttp-reality-self/subscription/base64.txt
/etc/vless-xhttp-reality-self/subscription/clash.yaml
/etc/vless-xhttp-reality-self/subscription/index.html
/usr/local/bin/vless-xhttp-reality-self-subscription-server.py
/etc/systemd/system/vless-xhttp-reality-self-subscription.service
/usr/local/bin/cloudflared
/etc/systemd/system/vless-xhttp-reality-self-argo.service
/root/vless-xhttp-reality-self-argo-share.txt
/root/vless-xhttp-reality-self-argo-subscription-raw.txt
/root/vless-xhttp-reality-self-argo-subscription-base64.txt
/root/vless-xhttp-reality-self-argo-node-qr.png
```

## 已知限制

- 当前版本 **不含 ENC**
- 现阶段“保留已有网站自动迁移”仅对 **Nginx** 做了适配
- Apache / Caddy / 其他面板的自动迁移暂未实现
- 默认会覆盖：
  - `/usr/local/etc/xray/config.json`
  - `/etc/nginx/conf.d/vless-xhttp-reality-self.conf`
- 但脚本会先把检测到的旧配置备份到 `/root/vless-xhttp-reality-self-backup/`
- 自动回滚依赖最近一次成功生成的备份
- `examples/` 目录仍只提供 **Xray 客户端示例**；安装脚本会动态导出 HY2 / AnyTLS / Argo 分享文件
- `sing-box` 对 XHTTP 的完整兼容性建议单独验证后再补充
- Hysteria2 当前使用 **password auth**
- Hysteria2 现支持可选 `obfs: salamander`
- Hysteria2 现额外导出 `pinSHA256` 与桌面端友好配置
- Hysteria2 当前默认更偏向桌面客户端兼容模式；Clash / mihomo 智能订阅默认不启用端口跳跃
- AnyTLS 当前使用 mihomo 作为服务端内核
- AnyTLS 已导出 `anytls://` URI，但不同客户端对 AnyTLS URI 的支持程度不同；Clash / mihomo YAML 仍是优先推荐方式
- AnyTLS 是客户端直连随机高位 TCP 端口，云安全组/系统防火墙必须放行该端口
- 如果域名使用 Cloudflare，AnyTLS 这类直连节点应使用 **DNS-only / 灰云**，不能走橙云代理；Argo 通不代表 AnyTLS 高位端口可达
- mihomo 当前不支持 AnyTLS + REALITY 组合
- 智能订阅的自动识别基于客户端 `User-Agent`；识别不准时请使用 `?target=...` 强制指定
- 智能订阅服务监听随机高位 HTTPS 端口，需要手动放行服务器防火墙和云安全组
- Argo 默认 Quick Tunnel 的 `trycloudflare.com` 域名不是稳定域名；固定域名需使用 Cloudflare Named Tunnel Token 模式，并在 Cloudflare 后台把 Public Hostname 指向脚本显示的本地端口
- 当前节点信息输出偏向 SSH 终端展示

## 仓库结构

```text
.
├─.github/
│  └─workflows/
│     └─shellcheck.yml
├─docs/
│  ├─CHANGELOG.md
│  └─ROADMAP.md
├─examples/
│  └─client-xray.json
├─scripts/
│  └─install.sh
├─.gitignore
├─LICENSE
└─README.md
```

## 开发路线

后续建议优先完善：

1. 多域名 / 多用户支持
2. 补充 GitHub Release 与版本号流程
3. 更多环境兼容性测试
4. 订阅页面与更多客户端兼容性测试
5. 更细粒度自动回滚

更多计划见：[docs/ROADMAP.md](./docs/ROADMAP.md)

## 参考资料

- [XHTTP 文档](https://xtls.github.io/en/config/transports/xhttp.html)
- [REALITY 文档](https://xtls.github.io/en/config/transport.html)
- [steal_oneself 示例](https://github.com/chika0801/Xray-examples/tree/main/VLESS-XHTTP-REALITY/steal_oneself)
- [Hysteria 2 Full Server Config](https://v2.hysteria.network/docs/advanced/Full-Server-Config/)
- [Hysteria 2 URI Scheme](https://v2.hysteria.network/docs/developers/URI-Scheme/)
- [mihomo AnyTLS inbound](https://wiki.metacubex.one/ru/config/inbound/listeners/anytls/)
- [mihomo AnyTLS proxy](https://github.com/MetaCubeX/Meta-Docs/blob/main/docs/config/proxies/anytls.ru.md)
- [AnyTLS reference implementation](https://github.com/anytls/anytls-go)
- [Cloudflare Quick Tunnels](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/do-more-with-tunnels/trycloudflare/)
- [Cloudflare Named Tunnel](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/get-started/create-remote-tunnel/)
- [cloudflared GitHub](https://github.com/cloudflare/cloudflared)

## License

MIT
