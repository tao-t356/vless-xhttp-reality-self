# vless-xhttp-reality-self

[![ShellCheck](https://github.com/tao-t356/vless-xhttp-reality-self/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/tao-t356/vless-xhttp-reality-self/actions/workflows/shellcheck.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](./LICENSE)

一个面向 **Debian / Ubuntu** 的 GitHub 版本菜单脚本，用于快速部署：

- VLESS
- XHTTP
- REALITY
- Hysteria2
- AnyTLS（mihomo / Clash 系）
- Shadowsocks-2022（mihomo / Clash 系）
- Argo / Cloudflare Quick Tunnel
- 智能订阅
- 偷自己域名（steal oneself）
- 本地伪装站

> 当前仓库版本 **不包含 ENC**。  
> 原因：当前 Xray 版本下，`fallbacks` 与 `decryption` 组合存在限制；后续如上游兼容性更完善，再单独补充。

## 项目特点

- 菜单式交互，适合直接上手
- 自动安装 Xray / Nginx / acme.sh / mihomo / cloudflared
- 自动申请并安装 Let's Encrypt 证书，邮箱默认使用已保存值或 `admin@完整域名`
- 自动部署本机伪装站
- 安装前自动备份旧配置
- 自动检测并迁移现有 **Nginx 443 网站** 到 `127.0.0.1:8443`
- 默认一键安装会尝试安装 **XanMod / BBRv3** 内核；按 CPU 自动选择 x64v1/v2/v3 包，包不可用时自动跳过换内核，并继续应用 TCP/BBR 调优
- BBR3 + FQ 调优吸收 vps-tcp-tune 的核心思路：按内存自动选择 TCP buffer，补充 `tcp_notsent_lowat`、`tcp_syncookies`、`tcp_max_tw_buckets`，并清理 `/etc/sysctl.conf` 中的冲突项
- `443` 使用 REALITY
- 内部通过 `fallback -> @xhttp`，VLESS + XHTTP 沿用第一版默认参数：不显式写 `mode`，分享链接不带 `mode=`
- 支持额外启用 **Hysteria2 / 随机高位 UDP 端口**
- Hysteria2 复用同一域名和证书
- Hysteria2 支持可选 **obfs(salamander)**
- 支持额外启用 **AnyTLS / mihomo / 随机高位 TCP 端口**
- AnyTLS 复用同一域名和证书
- AnyTLS 导出 mihomo / Clash YAML，也导出 `anytls://` URI
- 支持额外启用 **Shadowsocks-2022 / mihomo / 随机高位 TCP+UDP 端口**
- Shadowsocks-2022 使用 `2022-blake3-aes-256-gcm`
- Shadowsocks-2022 导出 mihomo / Clash YAML，也导出 `ss://` URI
- 支持额外启用 **Argo / Cloudflare Quick Tunnel / VLESS-WS**
- Argo 不需要 Cloudflare 账号，使用 `trycloudflare.com` 临时域名
- Argo / cloudflared 每次启动后会异步刷新临时域名、Argo URL 与智能订阅；同时监听 cloudflared 日志变化，尽快覆盖 VPS 重启后域名变化的问题
- 自动生成智能订阅 HTTPS 服务：
  - 主链接按客户端 `User-Agent` 尽量自动返回合适格式
  - Clash / Clash Verge / mihomo 默认返回全量 YAML
  - 支持 `target=clash-stable` 保守 YAML，只发布 Argo / VLESS-WS 备用节点
  - 支持 v2rayN / V2Ray Base64
  - 支持 Raw URI 与浏览器 HTML 页面
  - 支持 `target=clash|mihomo|clash-full|clash-stable|v2rayn|raw|base64|html` 强制指定格式
- 安装时可选择：
  - 仅安装 VLESS
  - 仅安装 Hysteria2
  - 仅安装 AnyTLS
  - 仅安装 Shadowsocks-2022
  - 仅安装 Argo
  - 任意组合安装 VLESS / Hysteria2 / AnyTLS / Shadowsocks-2022 / Argo
  - 默认回车：VLESS + Hysteria2 + AnyTLS + Argo + Shadowsocks-2022 + BBRv3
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
- Shadowsocks-2022 默认走“轻量兼容备用”导出：
  - mihomo 独立 systemd 服务
  - 随机高位 TCP+UDP 端口，避免占用 `443`
  - 自动按 CPU 选择 `2022-blake3-aes-128-gcm` 或 `2022-blake3-chacha20-poly1305`
  - Clash / mihomo 订阅默认启用 `tfo` 与 IPv4 优先
  - 导出完整 mihomo / Clash YAML 与标准 `ss://` URI
- Argo 默认走“临时隧道优先”导出：
  - cloudflared 独立 systemd 服务
  - 本地 Xray 增加 VLESS-WS 入站
  - Cloudflare Quick Tunnel 通过 `http2` 转发到本机高位端口
  - cloudflared 独立写入 Argo 日志文件，优先从当前日志抓取 `trycloudflare.com` 域名
  - cloudflared 启动后通过独立刷新服务异步刷新 Argo URL / 智能订阅 / 合并订阅
  - Argo 会监听 cloudflared 日志变化，新 `trycloudflare.com` 写入后立即触发订阅刷新
  - Argo 开机刷新定时器会在 VPS 启动 5 秒后自动检查新 `trycloudflare.com`，之后每 10 分钟兜底检查一次
  - 如果当前新 Argo 域名尚未出现，智能订阅会临时移除旧 Argo，避免客户端拉到上一次启动留下的坏节点
  - 导出 VLESS-WS-TLS URI，URI path 使用标准 `/argo-随机值`
  - 智能订阅使用当前 cloudflared 日志中的 Quick Tunnel 域名，不再等待 HTTPS 探测通过才写入
  - 安装 / 重装默认使用更稳定的 `http2 + auto`，避免反复重启 Quick Tunnel 造成临时域名频繁变化；菜单中仍保留手动优选
- 自动输出简洁节点信息：
  - VLESS URL
  - Hysteria2 URL
  - AnyTLS URL
  - Shadowsocks-2022 URL
  - Argo URL
  - 智能订阅链接
  - 智能订阅二维码
- 自动生成各节点二维码 PNG，终端默认只显示智能订阅二维码
- 同域名重装优先复用现有证书，避免重复申请触发限流
- 提供重启服务与查看日志菜单
- 维护操作失败时自动回滚到最近备份
- 提供最近一次备份恢复菜单
- 支持一键重置 `UUID / path / shortId / REALITY key`、HY2 密码、AnyTLS 密码、Shadowsocks-2022 密码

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
  P["SS2022 Client"] --> Q["High TCP+UDP / Shadowsocks-2022"]
  K["Cloudflare Edge"] --> L["cloudflared Quick Tunnel"]
  L --> M["127.0.0.1 High TCP / VLESS-WS"]
  N["Clash / v2rayN / Shadowrocket"] --> O["High HTTPS / Smart Subscription"]
```

> AnyTLS 当前不和 REALITY 组合；脚本按 mihomo 支持方式使用证书 TLS，并单独监听随机高位 TCP 端口。
> Shadowsocks-2022 是客户端直连随机高位 TCP+UDP 端口；域名应直连服务器 IP（DNS-only / 灰云），不能走 Cloudflare 橙云代理。
> Argo 使用 Cloudflare Quick Tunnel，`trycloudflare.com` 域名是临时域名，服务重启后可能变化；脚本会在 cloudflared 写入新日志时异步刷新订阅，并通过开机定时器和订阅请求侧刷新兜底。当前新域名尚未出现时，订阅会临时不发布 Argo，避免旧坏节点。
> 默认安装选项 `7` 会通过 XanMod 官方源按 CPU 自动选择 `x64v1/v2/v3` 内核包；仍不可用时跳过换内核并继续安装协议。新内核必须重启 VPS 后才会生效；安装完成并输出节点后，脚本会提示回车立即重启。
> 如果 Let's Encrypt 对同一域名触发 7 天 5 张证书的 exact set 限流，脚本会自动尝试复用 acme.sh 缓存和脚本备份中的旧证书；找不到可用证书时需要等限流解除或换一个子域名。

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

## Argo 稳定策略

Argo 节点里显示的 `443` 是客户端连接 `trycloudflare.com` 的 Cloudflare 入口端口，不占用 VPS 公网 `443`。VPS 上实际监听的是 `127.0.0.1:随机高位端口`，由 cloudflared 转发到本机 Xray VLESS-WS 入站。

选择安装 Argo 时，脚本默认使用 `http2 + auto`，不在安装过程中反复重启 Quick Tunnel。订阅服务启动前和客户端拉取订阅时只做短刷新，不会因为 Argo 刷新而重启订阅服务自身。

每次安装 / 重装 Quick Tunnel 都会生成新的 `trycloudflare.com` 域名，需要使用最终输出的 Argo 节点或订阅。菜单中的 Argo 优选只影响 VPS 到 Cloudflare 的隧道链路；客户端到 Cloudflare 的入口仍建议在客户端侧另行测速。

## 智能订阅

安装完成后，菜单 `3) 查看节点信息 / URL / 二维码` 会输出类似：

```text
https://你的域名:随机高位端口/sub-随机路径
```

主链接会按客户端 `User-Agent` 尽量自动识别格式：

- Clash Verge / Clash / Stash：返回完整 YAML
- mihomo / Clash Full：返回完整 YAML
- v2rayN / V2Ray 系：返回 Base64
- 浏览器：返回 HTML 页面
- 未识别客户端：默认返回 Base64

也可以手动指定格式：

```text
https://你的域名:端口/路径?target=clash
https://你的域名:端口/路径?target=mihomo
https://你的域名:端口/路径?target=clash-full
https://你的域名:端口/路径?target=clash-stable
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
/etc/mihomo-ss2022/config.yaml
/etc/systemd/system/mihomo-ss2022.service
/root/vless-xhttp-reality-self-ss2022-mihomo-client.yaml
/root/vless-xhttp-reality-self-ss2022-share.txt
/root/vless-xhttp-reality-self-ss2022-subscription-raw.txt
/root/vless-xhttp-reality-self-ss2022-subscription-base64.txt
/root/vless-xhttp-reality-self-ss2022-node-qr.png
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
- `examples/` 目录仍只提供 **Xray 客户端示例**；安装脚本会动态导出 HY2 / AnyTLS / Shadowsocks-2022 / Argo 分享文件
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
- Shadowsocks-2022 当前使用 mihomo 作为服务端内核
- Shadowsocks-2022 是客户端直连随机高位 TCP+UDP 端口，云安全组/系统防火墙必须同时放行该端口的 TCP 和 UDP
- 如果域名使用 Cloudflare，Shadowsocks-2022 这类直连节点应使用 **DNS-only / 灰云**，不能走橙云代理
- 智能订阅的自动识别基于客户端 `User-Agent`；识别不准时请使用 `?target=...` 强制指定
- Clash Verge 默认建议直接导入智能订阅主链接，或使用 `?target=clash`；该入口发布完整五协议 YAML
- 如果完整 YAML 在旧内核里全红，可临时使用 `?target=clash-stable`；该入口只发布 Argo / VLESS-WS 保守节点
- VLESS + XHTTP-REALITY、AnyTLS 等节点需要较新的 mihomo 内核
- 智能订阅服务监听随机高位 HTTPS 端口，需要手动放行服务器防火墙和云安全组
- Clash / mihomo 订阅里的 Hysteria2 必须带有效 `sni`；旧安装刷新订阅后如果仍看到 `sni: ""`，请先执行菜单 `5) 重启服务` 或 `3) 查看节点信息 / URL / 二维码` 重新生成订阅
- Argo 使用 Cloudflare Quick Tunnel，`trycloudflare.com` 域名不是稳定域名，服务重启或重装后可能变化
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
- [mihomo Shadowsocks inbound](https://wiki.metacubex.one/ru/config/inbound/listeners/ss/)
- [mihomo Shadowsocks proxy](https://wiki.metacubex.one/config/proxies/ss/)
- [AnyTLS reference implementation](https://github.com/anytls/anytls-go)
- [Cloudflare Quick Tunnels](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/do-more-with-tunnels/trycloudflare/)
- [cloudflared GitHub](https://github.com/cloudflare/cloudflared)

## License

MIT
