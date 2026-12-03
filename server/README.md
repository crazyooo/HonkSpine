# HonkSpine 联机排行榜服务端（VPS 自托管）

零外部依赖（Python 3.10+ 标准库 + SQLite WAL），自带：
- 全服日榜 / 周榜 API + 好友房（6 位邀请码）+「📣 隔空嘎他一下」
- 基础防刷分速率门控 + `user_uuid` / `auth_token` 绑定防冒充
- 开箱即用的深色游戏风**公开网页实时排行榜**（访问 `/` 即可嵌入或挂到你的个人域名！）

## 一键 Docker 部署到你的 VPS

```bash
cd server
docker compose up -d --build
```

验证服务存活：

```bash
curl http://127.0.0.1:8787/healthz
```

## 绑定个人域名 + 自动 HTTPS（推荐 Caddy）

把你的域名（例如 `goose.yourdomain.com`）的 A 记录指到 VPS IP，在 Caddyfile 里加 3 行即可自动签发 HTTPS 证书：

```caddy
goose.yourdomain.com {
    reverse_proxy 127.0.0.1:8787
}
```

或在 Nginx 里反代：

```nginx
location / {
    proxy_pass http://127.0.0.1:8787;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
}
```

配置完成后：
1. 浏览器访问 `https://goose.yourdomain.com` 即可看到实时全服脊柱天梯网页；
2. 在 HonkSpine macOS 客户端里打开 **「🌐 联机排名」**，填入 `https://goose.yourdomain.com` 和昵称，立刻与互联网上的朋友一起冲榜！
