# vless-xhttp-reality-self

[![ShellCheck](https://github.com/tao-t356/vless-xhttp-reality-self/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/tao-t356/vless-xhttp-reality-self/actions/workflows/shellcheck.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](./LICENSE)

一个面向 **Debian / Ubuntu** 的菜单脚本，用于快速部署 sing-box 服务端节点、Cloudflare Tunnel 和智能订阅。

## 当前核心

- 服务端核心统一为 **sing-box**
- VLESS 使用 **TCP + REALITY**
- REALITY 仍支持“偷自己”：握手目标指向本机 Nginx 伪装站 `127.0.0.1:8443`
- Hysteria2 / AnyTLS / Shadowsocks-2022 / Argo 本地 VLESS-WS 入站都写入同一个 sing-box 配置
- Argo 使用 `cloudflared` Quick Tunnel，免 Cloudflare 账号配置
- Clash / Clash Verge / mihomo 智能订阅默认输出完整 YAML
- Clash YAML 只有一个 `PROXY` 手选分组，不再生成额外 `AUTO` 测速组

> 仓库名仍保留 `xhttp` 是历史原因。当前脚本已将服务端 VLESS 从 XHTTP REALITY 改为 TCP REALITY。

## 支持协议

- VLESS TCP REALITY
- Hysteria2
- AnyTLS
- Shadowsocks-2022
- Argo / Cloudflare Quick Tunnel / VLESS-WS
- HTTPS 智能订阅

## 项目特点

- 菜单式安装、重启、日志、卸载、备份恢复
- 自动安装 sing-box / Nginx / acme.sh / cloudflared
- 自动申请并安装 Let's Encrypt 证书
- 自动部署本机伪装站
- 自动检测并迁移现有 **Nginx 443 网站** 到 `127.0.0.1:8443`
- 默认一键安装可同时部署五种协议、BBRv3 内核和 VPNGate TOP20 出站
- Hysteria2 支持可选 `obfs: salamander`
- AnyTLS 导出 Clash / mihomo YAML 和 `anytls://` URI
- Shadowsocks-2022 自动按 CPU 选择 `2022-blake3-aes-128-gcm` 或 `2022-blake3-chacha20-poly1305`
- Argo 默认使用免账号 Quick Tunnel；客户端连接地址固定导出为 `www.visa.com:443`，SNI / Host 使用当前 trycloudflare.com 域名
- 维护操作失败时会尝试自动回滚到最近备份

## 架构说明

```mermaid
flowchart TD
  A["Client"] --> B["443 / sing-box VLESS TCP REALITY"]
  B --> C["REALITY handshake -> 127.0.0.1:8443"]
  C --> D["Nginx fake/self site"]
  E["Hysteria2 Client"] --> F["High UDP / sing-box Hysteria2"]
  G["Clash / mihomo Client"] --> H["High TCP / sing-box AnyTLS"]
  I["SS2022 Client"] --> J["High TCP+UDP / sing-box Shadowsocks-2022"]
  K["Cloudflare Edge"] --> L["cloudflared Named / Quick Tunnel"]
  L --> M["127.0.0.1 High TCP / sing-box VLESS-WS"]
  N["Clash / v2rayN / Shadowrocket"] --> O["High HTTPS / Smart Subscription"]
```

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

安装内容可单选或组合：

```text
1) VLESS-TCP-REALITY（sing-box）
2) Hysteria2（sing-box）
3) AnyTLS（sing-box 服务端 / Clash 系客户端）
4) Argo / Cloudflare Tunnel（免账号 Quick Tunnel）
5) Shadowsocks-2022（sing-box 服务端 / TCP+UDP）
6) VLESS + Hysteria2 + AnyTLS + Argo + Shadowsocks-2022（不强制换内核）
7) VLESS + Hysteria2 + AnyTLS + Argo + Shadowsocks-2022 + BBRv3
8) VLESS + Hysteria2 + AnyTLS + Argo + Shadowsocks-2022 + BBRv3 + VPNGate TOP20 出站（推荐，回车默认）
```

## 智能订阅

安装完成后，菜单 `3) 查看节点信息 / URL / 二维码` 会输出类似：

```text
https://你的域名:随机高位端口/sub-随机路径
```

主链接会按客户端 `User-Agent` 尽量自动识别格式：

- Clash Verge / Clash / Stash：返回完整 YAML
- mihomo / Clash Full：返回完整 YAML
- Shadowrocket：返回全量 Base64
- v2rayN / V2Ray 系：返回 Base64
- 浏览器：返回 HTML 页面
- 未识别客户端：默认返回 Base64

也可以手动指定格式：

```text
https://你的域名:端口/路径?target=clash
https://你的域名:端口/路径?target=mihomo
https://你的域名:端口/路径?target=clash-full
https://你的域名:端口/路径?target=shadowrocket-full
https://你的域名:端口/路径?target=v2rayn
https://你的域名:端口/路径?target=raw
```

`target=clash-full` / `target=mihomo` 默认发布全量节点。`target=clash-stable` 仍可手动使用，只发布兼容性更高的 Argo / VLESS-WS 备用节点。
`target=shadowrocket-full` 作为 Shadowrocket 入口发布全量 Base64；`target=shadowrocket` 仍作为兼容别名返回同样内容。

### VPNGate TOP20 聚合订阅

菜单 `10) VPNGate TOP20 聚合订阅` 会从 VPNGate 拉取 OpenVPN 节点，按全局延时优先、速度次优筛选 TOP 20。脚本会在 VPS 上同时维护这些 OpenVPN 隧道，并把每个隧道挂到一个仅本机可访问的 SOCKS5 出口。

客户端订阅里不会暴露裸 SOCKS5。每个 VPNGate 节点都会包装成一个 VLESS/REALITY 节点，客户端先连到你的 VPS 加密入口，再由 sing-box 在 VPS 内部分流到对应的 VPNGate 出口。

客户端里看到的节点名类似：

```text
VPN-JP-住宅1
VPN-KR-机房1
VPN-US-住宅1
```

国家和 `住宅/机房/移动` 只用于识别，不参与优先级。启用前需要先安装 VLESS-TCP-REALITY；不需要对公网放行 VPNGate 内部 SOCKS5 端口范围。

## 闭源二进制发布

如果不想公开源码，可以使用“私有源码仓库 + 公开安装器 + GitHub Release 二进制包”的模式，详见 [docs/CLOSED_SOURCE_RELEASE.md](docs/CLOSED_SOURCE_RELEASE.md)。

## 快速开始

### 克隆仓库后运行

```bash
git clone https://github.com/tao-t356/vless-xhttp-reality-self.git
cd vless-xhttp-reality-self
chmod +x ./scripts/install.sh
sudo ./scripts/install.sh
```

### 一行命令运行

```bash
bash <(curl -Ls https://raw.githubusercontent.com/tao-t356/vless-xhttp-reality-self/main/install.sh)
```

## 安装前要求

- 系统：Debian / Ubuntu
- 权限：`root`
- 域名已解析到当前服务器
- `80` 端口可用于签发证书
- 如果已有网站，当前版本优先支持 **Nginx**
- 云厂商安全组和系统防火墙需放行脚本输出的高位 TCP/UDP 端口

## 主要写入路径

```text
/usr/local/bin/sing-box
/etc/sing-box/config.json
/etc/systemd/system/sing-box.service
/etc/systemd/system/sing-box.service.d/10-vless-xhttp-reality-self-limits.conf
/etc/nginx/conf.d/vless-xhttp-reality-self.conf
/var/www/vless-xhttp-reality-self
/etc/ssl/vless-xhttp-reality-self
/etc/vless-xhttp-reality-self/install.env
/etc/vless-xhttp-reality-self/subscription/
/usr/local/bin/vless-xhttp-reality-self-subscription-server.py
/etc/systemd/system/vless-xhttp-reality-self-subscription.service
/usr/local/bin/cloudflared
/etc/systemd/system/vless-xhttp-reality-self-argo.service
/etc/systemd/system/vless-xhttp-reality-self-argo-refresh.service
/etc/systemd/system/vless-xhttp-reality-self-argo-refresh.timer
/etc/systemd/system/vless-xhttp-reality-self-argo-refresh.path
/root/vless-xhttp-reality-self-*-share.txt
/root/vless-xhttp-reality-self-*-subscription-raw.txt
/root/vless-xhttp-reality-self-*-subscription-base64.txt
/root/vless-xhttp-reality-self-*-node-qr.png
```

旧版本生成的 Xray / Hysteria / mihomo 配置会在备份恢复和卸载清理中兼容处理，但新安装不会再把它们作为服务端核心。

## 已知限制

- 当前版本不包含 ENC
- VLESS 已改为 TCP REALITY；不再发布 XHTTP 节点
- 现阶段“保留已有网站自动迁移”仅对 Nginx 做了适配
- 申请证书使用 HTTP-01；如果域名有 AAAA 记录，AAAA 必须指向当前 VPS 的 IPv6，且云安全组/系统防火墙需要放行 TCP 80/IPv6
- 域名启用 AAAA 后，VLESS 443、智能订阅 HTTPS 高位端口，以及 AnyTLS / Shadowsocks-2022 / Hysteria2 的直连端口也需要放行 IPv6；脚本会让公开 sing-box 入站和订阅服务使用双栈监听
- AnyTLS、Shadowsocks-2022、Hysteria2 是客户端直连高位端口，域名应使用 DNS-only / 灰云
- Hysteria2 是 UDP 协议，需要放行脚本输出的 UDP 真端口；端口跳跃范围只给高级客户端使用，Clash / mihomo 智能订阅默认使用单端口
- Cloudflare 橙云不适合直连高位端口节点；Argo 节点除外
- 如果域名没有 A 记录但 VPS 有公网 IPv4，脚本会在直连协议分享 URI 中优先使用公网 IPv4 作为连接地址，并继续保留域名作为 SNI / REALITY serverName
- Argo 使用 Quick Tunnel，`trycloudflare.com` 域名不是稳定域名，服务重启或重装后可能变化；订阅会用 `www.visa.com` 作为连接地址，SNI / Host 仍使用当前 Tunnel 域名
- Clash Verge 建议直接导入智能订阅主链接，或使用 `?target=clash`
- 智能订阅服务监听随机高位 HTTPS 端口，需要放行服务器防火墙和云安全组

## 参考资料

- [sing-box 文档](https://sing-box.sagernet.org/)
- [REALITY 文档](https://xtls.github.io/en/config/transport.html)
- [Hysteria 2 文档](https://v2.hysteria.network/docs/)
- [mihomo 配置文档](https://wiki.metacubex.one/)
- [Cloudflare Quick Tunnels](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/do-more-with-tunnels/trycloudflare/)
- [cloudflared GitHub](https://github.com/cloudflare/cloudflared)

## License

MIT
