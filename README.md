# vless-xhttp-reality-self

GitHub 版本的一键菜单脚本：

- VLESS
- XHTTP
- REALITY
- 偷自己域名（steal oneself）
- Debian / Ubuntu

> 当前仓库版本 **不包含 ENC**。  
> 原因：`fallbacks` 与 `decryption` 组合在当前 Xray 版本下存在限制，后续再单独完善。

## 功能

- 一键安装 Xray / Nginx / acme.sh
- 申请并安装 Let's Encrypt 证书
- 自动部署本地伪装站
- 443 端口使用 REALITY
- 内部通过 `fallback -> @xhttp`
- 菜单式操作
  - 全新安装 / 重装
  - 重签 / 续签证书
  - 查看节点信息
  - 查看服务状态
  - 卸载

## 目录结构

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

## 使用

### 方式一：本地运行

```bash
git clone https://github.com/YOUR_NAME/vless-xhttp-reality-self.git
cd vless-xhttp-reality-self
chmod +x ./scripts/install.sh
sudo ./scripts/install.sh
```

### 方式二：后续发布到 GitHub 后直接运行

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/YOUR_NAME/vless-xhttp-reality-self/main/scripts/install.sh)
```

## 菜单

```text
1) 全新安装 / 重装
2) 重签 / 续签证书
3) 查看节点信息
4) 查看服务状态
5) 卸载
0) 退出
```

## 注意

- 当前版本默认会写入：
  - `/usr/local/etc/xray/config.json`
  - `/etc/nginx/conf.d/vless-xhttp-reality-self.conf`
- 默认伪装站监听在 `127.0.0.1:8001`
- 当前版本更适合新机或测试机
- **尚未做“保留已有 443 网站并自动迁移”的安全处理**
- 当前仓库只提供 **Xray 客户端示例**
- `sing-box` 是否完整兼容 XHTTP 请以后再单独验证后补充；不要先放未验证配置

## 开发建议

后续建议优先完善：

1. 保留已有 Nginx 站点并自动迁移到 8443
2. 自动备份 / 回滚
3. 输出更多客户端配置
4. 日志查看与故障排查
5. GitHub Release 打包

## 参考

- [XHTTP 文档](https://xtls.github.io/en/config/transports/xhttp.html)
- [REALITY 文档](https://xtls.github.io/en/config/transport.html)
- [steal_oneself 示例](https://github.com/chika0801/Xray-examples/tree/main/VLESS-XHTTP-REALITY/steal_oneself)

## License

MIT
