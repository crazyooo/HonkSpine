# 自建大鹅督察官网和好友榜

一个域名就能提供桌面版预览、三轮反应赛、邀请页、下载入口、表情包、日榜、周榜和好友房。只依赖 Python 3.10+ 标准库和 SQLite。桌面客户端仍在本机处理画面。

从 v0.4 开始，请**同时部署 `app.py` 和整个 `web/` 目录**。静态内容在进程启动时按文件名单载入。不要把数据库、配置或源码所在目录直接作为静态站点。

## 用 Docker Compose 运行

在项目根目录执行，示例域名请换成自己的。

```sh
cd server
export HONK_PUBLIC_URL=https://goose.example.com
docker compose up -d --build
curl -fsS http://127.0.0.1:8787/healthz
```

宿主机仅绑定 `127.0.0.1:8787`，数据保存在 `server/data/`，构建时仅传入程序及静态资源。需要长期保留配置时，将环境变量保存在服务器私有环境文件中，不提交到仓库。

## 直接运行

```sh
cd server
HONK_HOST=127.0.0.1 HONK_PUBLIC_URL=http://127.0.0.1:8787 python3 app.py
```

浏览器打开 <http://127.0.0.1:8787/>。正式环境请交给进程管理器运行，使用有权读程序、写数据目录的独立用户。让反向代理提供 HTTPS，限制请求大小、连接数和超时。使用 CDN 时也请加密回源，跳过 API 缓存，避免在代理访问日志中记录房码和请求体。

例如，已有 DNS 的独立子域可以使用 Caddy。

```caddy
goose.example.com {
    reverse_proxy 127.0.0.1:8787
}
```

朋友在两端客户端填写同一个 HTTPS 源站地址即可。使用独立域名根路径，不要加子目录。邀请不会让应用自动切换服务器。域名不同，身份也独立。

| 环境变量 | 作用 |
| --- | --- |
| `HONK_PUBLIC_URL` | 本站的完整地址，用于分享预览和规范链接。直接运行默认官方站，Compose 默认本机，自建时请显式设置 |
| `HONK_SITE_TITLE` | 页签和分享标题 |
| `HONK_DOWNLOAD_URL` | 默认 GitHub Releases 最新版本。设为自己的发布页后，下载按钮统一跳到该页 |
| `HONK_TZ_OFFSET_HOURS` | 全服以固定整小时偏移结算，默认 UTC+8。取值 -23 到 23。每周一换周 |
| `HONK_HOST` / `PORT` | Python 直接运行默认监听 0.0.0.0 和 8787。本机反代时请显式设为 127.0.0.1。容器内保留默认监听 |
| `HONK_DB_PATH` | 默认程序旁的 `data/honkspine.db`，容器内为 `/data/honkspine.db` |
| `HONK_QUIET=1` | 关闭 Python 的请求日志 |

## 接口与隐私

| 方法 | 路径 | 用途 |
| --- | --- | --- |
| GET | `/healthz` | 进程健康检查 |
| GET | `/api/v1/leaderboard?scope=global&period=today` | 公开榜。周榜用 `period=week`，好友房用 `scope=room&room_code=…`。默认 50 行、最多 100 行，人数及达标数统计整个范围 |
| POST | `/api/v1/heartbeat` | 同步身份、分数、昵称、状态和可见范围，取回提醒 |
| POST | `/api/v1/rooms`、`/api/v1/rooms/join`、`/api/v1/rooms/leave` | 创建、加入、退出 |
| POST | `/api/v1/poke` | 同房提醒，向同一人发送后冷却 10 分钟 |

- 新身份默认不公开。老客户端省略可见范围时保留原设置。持码可看可加入，房码不具有严格的访问控制能力。房间榜不适合存放敏感信息。
- 网站不写入游戏分数，不申请摄像头。战报数字和反应赛结果编码在 URL 片段中，属于玩家自述。查看房间时会向服务器查询房码。服务器保留玩家标识、凭据摘要、昵称、成绩、状态和房间记录等，客户端停止同步不会删除既有记录。
- v0.4 客户端会核对服务器日期及偏移。心跳跨日返回 409 时先校时再重新计算。旧客户端可继续连接。速率限制用于减少异常增分，无法验证玩家是否真的坐直。

## 升级和回退

1. 保留旧程序、配置和整个静态资源版本。在线备份 SQLite 时使用 SQLite Backup API 或 `sqlite3` 的 `.backup`，再用 `PRAGMA quick_check` 验证。只复制主文件可能漏掉 WAL 中的新数据。
2. 用临时数据库在回环地址试跑新程序，核对首页、`/main.js`、`/social.png`、`/console.png`、`/HonkSpine-stickers.zip`、健康检查和排行榜。v0.5 新增的 `/#preview` 可以模拟两种提醒，不申请摄像头，不写榜单。升级自 v0.4 时无须修改数据库结构。
3. 切换程序与静态资源后重启，检查反代后的 HTTPS 地址。核对旧服务配置里是否还指定了过时的 `HONK_SITE_TITLE`，检查公开的网页标题、`og:title` 和分享图。页面响应要求中间节点保留原文，反向代理和 CDN 不要额外注入统计脚本。v0.4 启动会新增 `score_budget` 表，无需手动清库。
4. 如遇异常，先恢复旧程序和对应静态资源，继续使用当前数据库并重启。避免用旧备份覆盖上线后的新增记录。

完整流程和测试命令见[发布说明](../docs/releasing.md)。
