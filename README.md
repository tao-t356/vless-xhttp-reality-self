# vless-xhttp-reality-self

[![ShellCheck](https://github.com/tao-t356/vless-xhttp-reality-self/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/tao-t356/vless-xhttp-reality-self/actions/workflows/shellcheck.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](./LICENSE)

一个面向 **Debian / Ubuntu** 的 GitHub 版本菜单脚本，用于快速部署：

- VLESS
- XHTTP
- REALITY
- Hysteria2
- 偷自己域名（steal oneself）
- 本地伪装站

> 当前仓库版本 **不包含 ENC**。  
> 原因：当前 Xray 版本下，`fallbacks` 与 `decryption` 组合存在限制；后续如上游兼容性更完善，再单独补充。

## 项目特点

- 菜单式交互，适合直接上手
- 自动安装 Xray / Nginx / acme.sh
- 自动申请并安装 Let's Encrypt 证书
- 自动部署本机伪装站
- 安装前自动备份旧配置
- 自动检测并迁移现有 **Nginx 443 网站** 到 `127.0.0.1:8443`
- `443` 使用 REALITY
- 内部通过 `fallback -> @xhttp`
- 支持额外启用 **Hysteria2 / UDP 443**
- Hysteria2 复用同一域名和证书
- Hysteria2 支持可选 **obfs(salamander)**
- 安装时可选择：
  - 仅安装 VLESS
  - 仅安装 Hysteria2
  - 同时安装 VLESS + Hysteria2
- Hysteria2 额外导出：
  - 官方客户端 YAML
  - sing-box 客户端 JSON
  - `pinSHA256`
  - 更接近 v2rayN 的兼容 URI
- Hysteria2 默认走“客户端兼容优先”导出：
  - 有效域名证书
  - `sni=你的域名`
  - `URI / YAML 默认使用 insecure=true`
  - 随机高位 UDP 端口范围（真端口跳跃）
  - 适合严格证书校验
  - 额外输出 `No Hop / v2rayN Import` 兼容链接
- Hysteria2 服务端默认补充：
  - `masquerade`
  - `quic` 窗口参数
- Hysteria2 客户端导出默认补充：
  - `fastOpen`
  - `transport.udp.hopInterval`
- 自动输出节点 URL
- 在同一个“节点信息”页面同时展示：
  - VLESS URL
  - Hysteria2 URL
  - 对应二维码
- 自动生成节点二维码 PNG，并支持终端显示二维码
- 同域名重装优先复用现有证书，避免重复申请触发限流
- 提供重启服务与查看日志菜单
- 维护操作失败时自动回滚到最近备份
- 提供最近一次备份恢复菜单
- 支持一键重置 `UUID / path / shortId / REALITY key`

## 架构说明

```mermaid
flowchart TD
  A["Client"] --> B["443 / VLESS + REALITY"]
  B --> C["fallback -> @xhttp"]
  C --> D["XHTTP inbound"]
  B --> E["target -> 127.0.0.1:8443"]
  E --> F["Nginx fake site"]
  G["Hysteria2 Client"] --> H["UDP 443 / Hysteria2"]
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
/root/vless-xhttp-reality-self-hy2-subscription-base64.txt
/root/vless-xhttp-reality-self-hy2-node-qr.png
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
- 当前仓库只提供 **Xray 客户端示例**
- `sing-box` 对 XHTTP 的完整兼容性建议单独验证后再补充
- Hysteria2 当前使用 **password auth**
- Hysteria2 现支持可选 `obfs: salamander`
- Hysteria2 现额外导出 `pinSHA256` 与桌面端友好配置
- Hysteria2 当前默认更偏向桌面客户端兼容模式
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
4. 更完整的订阅分发方式
5. 更细粒度自动回滚

更多计划见：[docs/ROADMAP.md](./docs/ROADMAP.md)

## 参考资料

- [XHTTP 文档](https://xtls.github.io/en/config/transports/xhttp.html)
- [REALITY 文档](https://xtls.github.io/en/config/transport.html)
- [steal_oneself 示例](https://github.com/chika0801/Xray-examples/tree/main/VLESS-XHTTP-REALITY/steal_oneself)
- [Hysteria 2 Full Server Config](https://v2.hysteria.network/docs/advanced/Full-Server-Config/)
- [Hysteria 2 URI Scheme](https://v2.hysteria.network/docs/developers/URI-Scheme/)

## License

MIT
