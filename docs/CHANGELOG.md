# Changelog

## 0.24.1 - 2026-12-21

- 菜单 3（一键 VLESS + Reality + Vision 免域名）与菜单 14（SK5 链式代理）新增并发 **REALITY SNI 自动扫描测速优选**（严格验证 TLS 1.3 + HTTP/2 `h2` + 证书有效，两阶段过滤 DNS 抖动后按最低延迟排序）
- 内置 39 个大陆可访、非 Cloudflare、非国内 CDN 的精选 REALITY SNI 池（含 `www.amd.com` 等大厂及大量冷门半导体/硬件/工业/工程软件/物流企业站），支持自动选最低延迟、Top 10 手动挑选、自定义域名实时校验及 `vless-xhttp-reality-self --scan-sni` 命令行测速
- 修复非 `itunes.apple.com` 免域名 SNI 下 `restart_services` / `renew_cert` / `show_logs` 误判本地 Nginx 的问题

## 0.24.0 - 2026-12-21

- 域名/免域名节点安装默认自动拉取 `SagerNet/sing-box` 最新稳定版（使用 GitHub Releases API 官方 SHA-256 校验，离线/限流时安全回退至已校验 `1.14.10`）；新增菜单 18 与 `--upgrade-sing-box` 原地升级（替换前先执行 `sing-box check`，启动异常自动回滚）
- 源码完整入仓并迁移至 GitHub Releases + GitHub Actions 自动发版；引导脚本与打包器解锁 `amd64` / `arm64` / `armv7` 多架构支持，新增 `--no-menu`、`VERSION=vX.Y.Z` 固定安装与旧版本清理
- 恢复并加固原生 Cloudflare Fixed / Named Argo Tunnel（基于 systemd `LoadCredential` 传递 Token，不落盘 `install.env`），菜单 17 支持随时切换 Quick / Named 模式及 IPv4/IPv6 优选地址
- 移除不安全的 PPTP 与旧版菜单 17（Alpine NAT），菜单 12 专注加固 **L2TP/IPsec**（UDP 1701 强制 IPsec policy、`TCPMSS` 钳制、移除 `3des`、`refuse-pap/chap/mschap`、随机初始凭据）
- 安全与兼容性全面加固：升级 `acme.sh` 至 `3.1.8`、`cloudflared` 至 `2026.12.2`；全量状态文件改用白名单 `safe_load_kv_file` 解析（移除 `source`）；订阅服务改用工作线程内非阻塞 TLS 1.2+、`--path-file` 及 Stash/Clash 兼容分档；`sing-box` 补齐 `dns` / `default_domain_resolver` / `ip_is_private` 拒绝规则、HY2 `masquerade` / `?mport=` / 冒号 `server_ports`、非 AES CPU SS-2022 单用户兼容与全线 IPv6 `[...]` 支持
- Python 出口池守护进程修复 Linux 保留路由表 `253/254/255` 冲突、OpenVPN 内联块净化器绕过、去除 `--capath`、加固 `PUSH_REPLY` 过滤、SOCKS5 fail-closed 认证、隧道内绑定 DNS 解析与 `selectors` 并发转发

## 0.19.11 - 2026-06-14

- 节点信息里的智能订阅输出精简为 Auto / Clash / mihomo / Shadowrocket / v2rayN / Raw URI 六项
- HTML 索引同步隐藏 Stable、单独 Base64 和 HTML 自引用入口，减少重复格式干扰

## 0.19.10 - 2026-06-14

- 菜单 3 和安装完成输出现在一次性打印全部智能订阅入口
- Shadowrocket 输出只保留全量 Base64 入口，并以 `Shadowrocket` 名称展示；`target=shadowrocket` 保留为全量 Base64 兼容别名

## 0.19.9 - 2026-06-14

- 直连协议分享 URI 新增 IPv4 兜底：域名没有 A 记录时，自动尝试使用 VPS 公网 IPv4 作为连接地址，SNI / REALITY serverName 仍保留域名
- Shadowrocket 专用订阅改为发布 Argo / VLESS Reality / Hysteria2 / Shadowsocks-2022，并排除 AnyTLS
- VLESS TCP REALITY URI 补充 `headerType=none`，Hysteria2 URI 补充 `alpn=h3`
- 全量 URI 订阅刷新时会重新生成各协议分享链接，避免继续发布旧连接地址

## 0.19.8 - 2026-06-14

- 智能订阅新增 Shadowrocket 专用 Base64 输出：`target=shadowrocket` 优先发布 Argo 节点，避免 iOS 端导入不稳定直连协议后出现“有延迟但不能上网”
- 保留 `target=shadowrocket-full` 作为全量 URI Base64，方便手动排查 VLESS / HY2 / AnyTLS / SS2022
- VLESS TCP REALITY 分享 URI 补充 `spx=/`，提高 Reality 客户端兼容性

## 0.19.7 - 2026-06-11

- Argo 新增 Cloudflare Named Tunnel 固定域名模式，默认复用安装开头输入的域名，不再额外要求填写 Argo 域名
- 固定模式只要求粘贴 Cloudflare Tunnel Token，并提示需要在 Zero Trust Public Hostname 中把 Service 指向脚本显示的本机端口
- Argo systemd 单元可按固定隧道写入 `cloudflared tunnel run --token`，分享文件和智能订阅会用固定域名作为 SNI / Host，同时保留 `www.visa.com:443` 作为客户端连接地址
- Quick Tunnel 仍保留为免账号回退选项，但会继续提示 `trycloudflare.com` 重启后可能变化

## 0.19.6 - 2026-06-11

- 菜单 1 的“全新安装 / 重装”现在按本次选择精确收敛协议；例如输入 `4` 只安装 Argo 时，会先清理旧 VLESS / HY2 / AnyTLS / Shadowsocks-2022 状态，避免旧协议被重新写回 sing-box 配置和订阅
- 补齐 `HY2_TLS_SNI` 默认值，避免 Argo-only 等未安装 HY2 的路径保存状态时遇到未初始化变量

## 0.19.5 - 2026-06-11

- IPv6 栈可用时，公开 sing-box 入站改为 `::` 双栈监听，并写入 `net.ipv6.bindv6only = 0`；IPv4-only 系统仍保留 `0.0.0.0`
- 智能订阅 HTTPS 服务改为 IPv6 双栈 socket，`AAAA` 解析到 VPS 时也能正常拉取订阅
- README 补充启用 AAAA 后需要放行 443、订阅高位端口和各协议高位端口的 IPv6 入站规则

## 0.19.4 - 2026-06-11

- 证书签发 / 续签前新增 A/AAAA 解析预检；检测到 AAAA 时会确认其指向当前 VPS 的全局 IPv6
- 域名存在 AAAA 时，acme.sh HTTP-01 standalone 自动追加 `--listen-v6`，避免 Let's Encrypt 走 IPv6 校验时 80 端口无监听导致 `Connection refused`
- ACME 失败提示补充 IPv6 安全组、防火墙、AAAA 指向错误等排查项

## 0.19.3 - 2026-06-11

- 安装摘要文案调整为按协议说明关键行为，明确 Argo 订阅连接地址固定为 `www.visa.com:443`、SNI / Host 使用当前 `trycloudflare.com`
- `sing-box` 已安装时只在首次检测到后打印一次版本信息，避免多协议安装时反复刷屏
- BBRv3 提示改为“尝试安装”，失败时继续协议安装，和脚本实际行为保持一致

## 0.19.2 - 2026-06-11

- Argo / Quick Tunnel 节点导出时固定连接地址为 `www.visa.com:443`，同时保留当前 `trycloudflare.com` 作为 TLS SNI 与 WebSocket Host
- Clash / mihomo 完整订阅和 `clash-stable` 订阅同步使用固定 Argo 连接地址，减少 Quick Tunnel 临时域名直接连接时的线路波动

## 0.19.1 - 2026-06-11

- Hysteria2 的 Clash / mihomo 智能订阅补充 `up` / `down` 带宽字段和 `ip-version: ipv4-prefer`，减少 Clash Verge 导入后 HY2 节点测速失败
- sing-box Hysteria2 入站不再显式写入 `ignore_client_bandwidth: false`，客户端 YAML / sing-box JSON 统一导出客户端带宽配置
- Hysteria2 分享信息补充 UDP 真端口和端口跳跃范围放行提示，便于排查云安全组或系统防火墙未放行 UDP 的情况

## 0.19.0 - 2026-06-11

- 服务端核心迁移为 sing-box，VLESS 改为 TCP REALITY，Hysteria2 / AnyTLS / Shadowsocks-2022 / Argo 本地 VLESS-WS 入站统一写入 `/etc/sing-box/config.json`
- REALITY 继续保留“偷自己”模式，握手目标改为本机 Nginx 伪装站 `127.0.0.1:8443`
- Argo 继续由 cloudflared 提供 Quick Tunnel，但本地后端改为 sing-box VLESS-WS 入站
- Clash / mihomo 智能订阅保持单一 `PROXY` 手选策略组，不生成额外 `AUTO` 测速组；VLESS 节点改为 `network: tcp`
- 安装、重启、状态、日志、证书续签、卸载等主动维护路径统一围绕 sing-box，旧 Xray / Hysteria / mihomo 服务只保留备份恢复和清理兼容
- README 更新为当前 sing-box / VLESS TCP REALITY 架构说明
- GitHub release API 获取增加重试和 JSON 完整性校验，避免网络中途 reset 时半截响应被 `jq` 解析导致安装中断
- 修复旧安装状态未保存 `HY2_TLS_SNI` 时，刷新 Clash / mihomo 订阅会导出 `sni: ""` 的问题；加载旧状态时会自动回填为当前域名
- 状态兼容逻辑会为旧安装回填缺失的 HY2 / AnyTLS / Shadowsocks-2022 连接地址字段，避免订阅刷新继续带出空字段
- Clash / mihomo VLESS TCP REALITY YAML 显式输出 `encryption: ""` 与 `packet-encoding: xudp`
- Clash / mihomo 智能订阅恢复为单一 `PROXY` 手选策略组，不再额外生成 `AUTO` 测速组，避免 Clash Verge 里出现两个分组
- 智能订阅新增 `target=clash-stable` / `target=stable`，只发布兼容性更高的 Argo / VLESS-WS 节点，便于 Clash Verge 先恢复基础可用性
- 智能订阅主链接和 `target=clash` / `target=clash-verge` 默认返回完整五协议 YAML；Argo / VLESS-WS 保守 YAML 仅通过 `target=clash-stable` 显式获取
- Clash / mihomo YAML 默认关闭 IPv6，并为代理节点解析补充直连 DNS 与 `ip-version: ipv4-prefer`，减少 Windows / Clash Verge 环境里 IPv6 或 DoH 抢跑导致的节点全红

## 0.18.18 - 2026-06-10

- 撤回 `argo-cf443` 备用入口，避免 Cloudflare 入口域名与 Quick Tunnel Host/SNI 组合在部分客户端或线路上不可用
- Argo 客户端参数回到更朴素的早期形态：`fp=chrome`，WebSocket `path` 不再追加 `?ed=2560`
- Clash / mihomo Argo 节点移除 WebSocket early-data 字段，优先恢复基础连通性

## 0.18.17 - 2026-06-10

- Argo 分享、Raw/Base64 订阅和 Clash / mihomo YAML 新增备用节点 `argo-cf443`
- `argo-cf443` 默认连接 Cloudflare 入口 `www.cloudflare.com:443`，同时保留当前 Quick Tunnel 域名作为 TLS SNI 和 WebSocket Host，方便客户端侧对比入口延迟
- 节点信息页的 Argo 区块会输出当前 Argo 的全部 URI，不再只显示第一条

## 0.18.16 - 2026-06-10

- 一键安装 / 重装 Argo 不再自动反复重启 Quick Tunnel 做优选，默认保留更稳定的 `http2 + auto`；手动菜单仍保留 Argo 优选能力
- Argo 分享与订阅生成不再等待 HTTPS 探测通过，拿到当前 `trycloudflare.com` 后立即写入，避免安装和刷新时刷屏等待
- 智能订阅请求侧 Argo 刷新改为短刷新，并且不再重启订阅服务自身，避免客户端拉取订阅时被中途断开
- Argo systemd 服务启动前会短暂等待本机 Xray VLESS-WS 端口可用，减少 cloudflared 先拿到域名但后端暂未就绪的空窗
- 刷新订阅时会同步重写订阅服务脚本和 systemd 单元，方便旧版本直接通过“重启服务”应用 Argo 订阅修复

## 0.18.15 - 2026-06-10

- VLESS + XHTTP-REALITY 恢复到第一版的连接形态：服务端、客户端 JSON 均不显式写 `xhttpSettings.mode`
- VLESS 分享 URI 移除 `mode=` 参数，回到早期 `type=xhttp&path=...` 格式
- 移除 VLESS Reality 侧 TCP Fast Open sockopt 以及 Clash / mihomo 订阅里的 VLESS `tfo` 字段，优先排除这些新增参数带来的延时波动

## 0.18.14 - 2026-06-10

- Argo 自动刷新不再读取旧 journal 的最近日志或 `systemctl status` 兜底，避免 VPS 重启后把上一次的 `trycloudflare.com` 旧域名重新写回订阅
- Argo 自动刷新在当前新域名尚未出现时会清理旧 Argo 分享文件，并临时从智能订阅中移除 Argo，避免客户端拉到 `-1` 的旧节点；新域名出现后会自动加回
- 智能订阅服务在被拉取时会短暂触发一次 Argo 刷新，作为 systemd path/timer 之外的请求侧兜底
- VLESS + XHTTP 默认模式回退到早期的 `stream-one`，优先恢复低延时表现
- 撤回 VLESS / Hysteria2 的客户端 IPv4 直连改动，恢复为域名连接、SNI 保持域名，并移除这两个协议 Clash / mihomo 订阅里的强制 IPv4 偏好

## 0.18.13 - 2026-06-10

- Argo 新增 `argo-refresh.path`，监听 cloudflared 日志变化；一旦新 `trycloudflare.com` 写入日志就立即触发订阅刷新，不再主要依赖定时器等待
- Argo 开机兜底定时器从 75 秒提前到 5 秒，刷新服务会持续等待新域名出现后再重写订阅
- 智能订阅服务启动前会先执行一次 Argo 订阅预刷新，避免 VPS 刚重启时先端出旧 Argo 地址
- VLESS + XHTTP-REALITY 客户端连接地址自动优先使用域名 A 记录解析到的 IPv4，SNI / REALITY serverName 仍保留原域名，减少 DNS/IPv6 绕路造成的延时抬高
- Hysteria2 分享与 Clash / mihomo 订阅同样优先使用 VPS IPv4 作为连接地址，`sni` 继续使用域名，并补充 `ip-version: ipv4-prefer`

## 0.18.12 - 2026-06-10

- Argo 自动刷新从 cloudflared 主服务的同步 `ExecStartPost` 改为独立 `argo-refresh.service`，避免第一次开机时刷新被启动时序卡住
- 新增 `argo-refresh.timer`：开机 75 秒后自动刷新一次，之后每 10 分钟兜底检查一次，解决 BBRv3 重启后 Quick Tunnel 域名变化但订阅仍是旧地址的问题
- cloudflared 启动后会用 `systemctl --no-block` 异步触发 Argo 刷新，不再阻塞隧道主服务
- Argo 自动刷新会检查当前订阅文件是否包含最新 `trycloudflare.com`，只有域名变化或订阅缺失/过期时才重写订阅
- 状态页和日志页补充 `argo_refresh` 定时器状态与刷新服务日志

## 0.18.11 - 2026-06-10

- Argo 服务启动后自动调用隐藏刷新命令，VPS 重启或 cloudflared 重启拿到新 `trycloudflare.com` 后会自动重写 Argo URL、智能订阅和合并订阅
- 安装 / 重装 Argo 时会把当前脚本保存到 `/usr/local/bin/vless-xhttp-reality-self.sh`，供 systemd 开机刷新使用
- Argo 自动优选测速改为只接受非 `000` HTTP 状态，避免失败请求被误算成 `1 ms`
- Argo 自动优选每个组合会先等待 HTTPS 可达，再参与延迟比较

## 0.18.10 - 2026-06-10

- Argo 吸收 nodejs-argo 的稳定思路：Quick Tunnel 默认改为 `http2`，自动优选仅测试 `http2 + auto/IPv4/IPv6`
- cloudflared 增加独立日志文件 `${STATE_DIR}/argo.log`，优先从当前日志抓取 `trycloudflare.com` 域名，减少 journald/旧域名误判
- Argo VLESS-WS URI 改为 `path=/argo-xxx?ed=2560` 兼容写法，并将客户端指纹调整为 `firefox`
- Argo Clash / mihomo 订阅同步使用 `firefox` 指纹，继续保留 WebSocket early-data YAML 字段

## 0.18.9 - 2026-06-10

- BBR3 + FQ 调优吸收 vps-tcp-tune 核心：按内存自动选择 TCP buffer，补充 `tcp_notsent_lowat`、`tcp_syncookies`、`tcp_max_tw_buckets`
- BBR 调优执行前自动备份并注释 `/etc/sysctl.conf` 中可能覆盖 TCP/BBR 的冲突项
- XanMod 内核安装改为按 CPU 自动选择 `x64v1/v2/v3` 包，避免不支持 x64v3 的机器直接跳过
- 修复 Let's Encrypt exact set 限流时脚本直接失败的问题：自动复用 acme.sh 缓存和脚本备份中的可用证书
- 菜单 2 证书续签失败时也会尝试回退到现有可用证书

## 0.18.8 - 2026-06-10

- 撤销 Argo 自动优选中的 WebSocket `101` 强制门槛，避免 Quick Tunnel 被误判为未就绪
- Argo 订阅恢复为拿到当前 `trycloudflare.com` 域名后立即写入，HTTPS 可达探测只作为提示
- 自动优选重新按 HTTPS 请求耗时比较 `quic/http2` 与 IPv4/IPv6/auto 组合

## 0.18.7 - 2026-06-10

- Argo 智能订阅写入前新增 WebSocket `101` 握手检测，避免发布未就绪或已失效的 Quick Tunnel 域名
- Argo Clash / mihomo 订阅固定 `alpn: http/1.1`，并补充 `skip-cert-verify: false` 与 WebSocket early-data 参数
- Shadowsocks-2022 新装 / 重置密码时自动按 CPU 指令集选择 cipher：有 AES 加速用 `2022-blake3-aes-128-gcm`，否则用 `2022-blake3-chacha20-poly1305`
- 状态页新增当前 Shadowsocks-2022 cipher 输出
- 移除 VLESS XHTTP 订阅里的并发复用限制，避免压低多线程测速结果

## 0.18.6 - 2026-06-10

- VLESS + XHTTP 默认模式从 `stream-one` 调整为吞吐优先的 `stream-up`
- VLESS 服务端 / 客户端 JSON 默认启用 TCP Fast Open sockopt
- 智能订阅中的 VLESS Clash / mihomo 节点补充 `tfo`、IPv4 优先与 XHTTP 复用限制，改善多线程测速吞吐
- Shadowsocks-2022 Clash / mihomo 客户端 YAML 与智能订阅默认补充 `tfo`、IPv4 优先
- TCP/BBR 调优补充 `optmem`、keepalive 与 UDP 最小收发缓存参数

## 0.18.5 - 2026-06-10

- 新增 Shadowsocks-2022（`2022-blake3-aes-256-gcm`）
- 使用 mihomo 独立服务监听随机高位 TCP+UDP 端口
- 默认安装选项 `7` 变为 VLESS + Hysteria2 + AnyTLS + Argo + Shadowsocks-2022 + BBRv3
- 智能订阅新增 `ss://` URI 与 Clash / mihomo YAML 节点
- 状态、日志、重启、重置密码、卸载、备份/恢复流程纳入 Shadowsocks-2022

## 0.12.8 - 2026-04-27

- HY2 默认输出 URL / 二维码 改为 `No Hop / v2rayN Import`
- 端口跳跃链接改为附加的 `Port Hopping / Advanced` 链接

## 0.12.7 - 2026-04-27

- 修复 `HY2_SUB_NOHOP_RAW_TXT` 未定义导致的安装中断

## 0.12.6 - 2026-04-27

- HY2 分享地址默认从公网 IP 改回域名
- 保持 `sni=域名`
- 继续保留：
  - 端口跳跃主链接
  - `No Hop / v2rayN Import` 链接

## 0.12.5 - 2026-04-27

- HY2 继续保留服务端端口跳跃
- 默认分享主链接恢复为单端口兼容导入链接
- 额外保留 `No Hop / v2rayN Import` 链接
- 避免 v2rayN 无法直接导入 `主端口,跳跃范围` URI 的问题

## 0.12.6 - 2026-04-27

- 恢复丢失的 HY2 端口跳跃辅助函数
- 重新启用服务端 iptables 端口跳跃转发
- 主分享恢复为 `主端口,跳跃范围`，并继续保留 `No Hop / v2rayN Import`

## 0.12.4 - 2026-04-27

- 新增 `No Hop / v2rayN Import` HY2 链接
- 端口跳跃模式下同时输出：
  - 真端口跳跃 URI
  - 单端口兼容导入 URI
- 更贴近 Misaka 提供 `url.txt` 和 `url-nohop.txt` 的思路

## 0.12.3 - 2026-04-27

- HY2 端口跳跃 URI 进一步向 Misaka 导出格式靠拢
- 端口跳跃 URI 改为：
  - `IP:主端口,跳跃范围`
  - `?insecure=1&sni=...`
- HY2 客户端 YAML 也同步改为 `insecure: true`

## 0.12.2 - 2026-04-27

- 修复 HY2 端口跳跃的 iptables 范围语法
- 将 iptables / ip6tables 的 `--dport` 从 `start-end` 改为正确的 `start:end`

## 0.12.1 - 2026-04-27

- 修复 HY2 真端口跳跃模式下误用单端口选择器的问题
- 现在会正确生成并输出 `serverPorts: 端口范围`

## 0.12.0 - 2026-04-27

- Hysteria2 默认改为官方原生真端口跳跃
- 自动选择随机高位 UDP 端口范围（1000 个端口）
- 客户端分享改为 `IP:端口范围`
- 状态文件新增 `HY2_PORT_RANGE`

## 0.11.1 - 2026-04-27

- HY2 默认不再询问 obfs，直接关闭
- 仅在确实需要申请/修复证书时才询问邮箱
- 已有可用证书时，安装流程跳过邮箱输入

## 0.11.0 - 2026-04-27

- HY2 切回严格证书模式
- 继续保留随机高位 UDP 端口
- HY2 现在默认：
  - 使用域名证书
  - `sni=你的域名`
  - `insecure=false`
- 不再默认使用自签 `www.bing.com` 方案

## 0.10.2 - 2026-04-27

- Hysteria2 默认端口改为随机高位 UDP 端口
- 进一步贴近 Misaka 的单独高位端口用法
- 状态页新增 `hy2_port`

## 0.10.0 - 2026-04-27

- Hysteria2 进一步按 Misaka 风格重构
- 默认使用独立自签证书：
  - `CN=www.bing.com`
  - `sni=www.bing.com`
- HY2 分享地址默认使用服务器公网 IP
- HY2 不再依赖 VLESS 的域名证书链
- 客户端导出进一步贴近 Misaka 结构

## 0.9.4 - 2026-04-27

- Hysteria2 服务端补充：
  - `masquerade.proxy.url`
  - `quic` 窗口参数
- Hysteria2 客户端 YAML 补充：
  - `quic`
  - `fastOpen`
  - `transport.udp.hopInterval`
- 进一步向 Misaka 风格靠拢

## 0.9.3 - 2026-04-27

- Hysteria2 默认改为客户端兼容优先导出
- URI 进一步向 Misaka 风格靠拢：
  - `insecure=1`
  - 保留 `sni` 与 `alpn`
  - 恢复 `:443/?...` 形式
- 官方 YAML / sing-box JSON 同步改为 `insecure: true`
- `pinSHA256` 改为仅作为可选参考信息保留

## 0.9.2 - 2026-04-27

- Hysteria2 的 obfs 交互调整为默认关闭
- 安装时提示“桌面客户端兼容优先，建议关闭 obfs”
- 进一步贴近 v2rayN 兼容使用方式

## 0.9.1 - 2026-04-27

- Hysteria2 URI 调整为更接近 v2rayN 兼容格式
- URI 现在默认：
  - 去掉 `:443/?` 中多余的 `/`
  - 保留 `alpn`、`insecure=0`、`allowInsecure=0`
  - 不再在 URI 中携带 `pinSHA256`
- `pinSHA256` 继续保留在官方 YAML 导出中

## 0.9.0 - 2026-04-27

- Hysteria2 新增桌面兼容导出
- 额外生成：
  - 官方客户端 YAML
  - sing-box 客户端 JSON
- Hysteria2 URI 增加兼容参数：
  - `pinSHA256`
  - `alpn`
  - `insecure=0`
  - `allowInsecure=0`

## 0.8.9 - 2026-04-27

- 修复 Hysteria2 生成纯字母数字密钥时的 `exit 141` 问题
- 原因是 `pipefail` 下 `tr | head` 提前触发 `SIGPIPE`
- 改为使用 Python 安全随机生成纯字母数字密钥

## 0.8.8 - 2026-04-27

- Hysteria2 的 `auth` 与 `obfsPassword` 改为默认生成纯字母数字
- 降低部分桌面客户端对 `%2F`、`%2B` 等特殊字符解析不稳定的问题

## 0.8.7 - 2026-04-27

- Hysteria2 新增可选 `obfs(salamander)`
- 安装 Hysteria2 时可选择是否启用 obfs
- Hysteria2 分享信息增加 `obfsPassword`
- 重置 Hysteria2 密码时，如启用了 obfs，会同步重置 obfs 密码

## 0.8.6 - 2026-04-26

- 移除菜单标题下方的版本副标题

## 0.8.5 - 2026-04-26

- 菜单标题调整为 “VLESS + Hysteria2 一键脚本”

## 0.8.4 - 2026-04-26

- 调整菜单标题文案为“VLESS 协议 + Hysteria2 协议 菜单版”
- 将副标题说明调整为“当前 VLESS 不含 ENC”

## 0.8.3 - 2026-04-26

- 精简“查看节点信息”页面
- 移除默认显示的：
  - 合并订阅原文
  - 浏览器访问提示

## 0.8.2 - 2026-04-26

- 合并“查看节点信息”与“查看二维码 / 订阅”
- 节点信息页现在直接输出：
  - VLESS URL
  - Hysteria2 URL
  - 二维码
  - 合并订阅原文
- 不再在节点信息页输出 Base64 订阅
- 主菜单精简为 9 项

## 0.8.0 - 2026-04-26

- 精简主菜单，移除分散的 Hysteria2 独立菜单项
- 菜单 1 现在可直接选择：
  - 仅安装 VLESS
  - 仅安装 Hysteria2
  - 同时安装 VLESS + Hysteria2
- 菜单 4 统一展示 VLESS / Hysteria2 / 合并订阅
- 菜单 8 改为统一“重置参数”
- 菜单 10 改为统一“卸载”

## 0.7.0 - 2026-04-26

- 新增 **VLESS + Hysteria2 合并订阅**
- 新增菜单：查看合并订阅（VLESS + HY2）
- 新增合并订阅文件：
  - `all-subscription-raw.txt`
  - `all-subscription-base64.txt`
- VLESS / Hysteria2 变更后自动刷新合并订阅

## 0.6.0 - 2026-04-26

- 集成 Hysteria2（UDP 443）
- Hysteria2 复用当前域名与证书
- 新增 Hysteria2 菜单：
  - 安装 / 重装
  - 查看节点
  - 查看二维码 / 订阅
  - 重置密码
  - 卸载
- 状态 / 日志 / 重启功能增加 Hysteria2 视角
- 备份 / 恢复流程纳入 `/etc/hysteria`

## 0.5.4 - 2026-04-26

- 修复同域名重复迁移时误报“未检测到可迁移的 Nginx 443 配置”
- 已迁移到目标端口 `127.0.0.1:8443` 的 Nginx 配置现在会被正确识别并跳过重复迁移

## 0.5.3 - 2026-04-26

- 修复同域名重装时重复申请证书导致的 Let’s Encrypt 限流问题
- 同域名重装优先复用当前可用证书
- 若本地证书文件缺失，则优先尝试从 `acme.sh` 缓存恢复

## 0.5.2 - 2026-04-26

- 精简“查看节点信息”输出，不再默认显示订阅/二维码文件路径
- 菜单明确标注“查看二维码 / 订阅（SSH）”
- 保留菜单 4 的终端二维码输出能力

## 0.5.1 - 2026-04-26

- 修复 Debian `os-release` 中 `VERSION` 覆盖脚本版本号的问题
- 修复 Xray `x25519` 新输出格式导致的密钥解析失败

## 0.5.0 - 2026-04-26

- 新增订阅原文输出
- 新增 Base64 订阅输出
- 新增节点二维码 PNG 输出
- 新增终端菜单：查看二维码 / 订阅
- 安装依赖新增 `qrencode`

## 0.4.0 - 2026-04-26

- 新增维护操作失败时的自动回滚
- 新增一键重置 `UUID / path / shortId / REALITY key`
- 菜单调整为 9 项，恢复备份和卸载顺延
- README 同步补充自动回滚与重置能力

## 0.3.0 - 2026-04-26

- 新增现有 **Nginx 443 网站自动迁移** 到 `127.0.0.1:8443`
- 新增最近一次备份恢复菜单
- 卸载时，如为迁移模式，可直接恢复旧站点配置
- 默认目标端口从 `8001` 调整为 `8443`
- 安装状态文件增加 `INSTALL_MODE / LAST_BACKUP_DIR`
- 新增 `--version`

## 0.2.0 - 2026-04-26

- 脚本新增版本号显示
- 安装前自动备份旧的 Xray / Nginx / 伪装站 / 证书 / 状态文件
- 增加系统适配检查
- 增加目标端口占用检查
- 增加菜单项：
  - 重启服务
  - 查看日志
- 将 REALITY 入站 `network` 调整为 `raw`
- 增加 `.gitattributes`，统一仓库文本文件为 LF

## 0.1.1 - 2026-04-26

- 优化 README 展示
- 补充架构说明、快速开始、安装前要求、主要写入路径、已知限制
- 将仓库链接更新为实际 GitHub 地址

## 0.1.0 - 2026-04-26

- 初始化 GitHub 仓库结构
- 添加菜单版安装脚本
- 支持：
  - 全新安装 / 重装
  - 重签 / 续签证书
  - 查看节点信息
  - 查看服务状态
  - 卸载
- 添加 Xray 示例客户端配置模板
