# v0.4 起的分享协议和发布流程

## 设计取舍

- 先给无需权限的反应赛，再提供桌面下载。反应赛只测输入时机。网页不采集画面、不代替客户端写榜，也不为挑战链接建立新账户。
- 分享链接使用 URL 片段。通用海报指向 `/#play`，`/#duel=` 带三轮耗时，`/#report=` 带日期、XP、最长连击、招架和暴击次数。成绩可由发送者构造，不能当作认证排名。聊天预览只使用通用封面。
- `/#room=` 带房码，持码者可看可加。查询房间榜会用到房码。只在用户主动操作时打开桌面应用。应用校验服务器来源并预填，须确认后才加入。Windows 免安装版不注册协议。全服公开范围和成为好友房成员分开。
- 个人记录按本地日统计。联机日以服务器的整小时 UTC 偏移为准。对账时保留跨日窗口内的负数扣款，展示和上报的最低分为零。五分钟挑战按最长连击判定，排名按 XP。升级前缺少的分时统计不能凭空重建。
- 官网、两端图标和桌宠共用 `server/web/goose.svg`。网站依赖整套 `server/web/`。二维码代码和字体许可随资源分发。修改图形时用 `python3 scripts/render-social.py` 重绘封面、贴纸和通用海报，并核对支持的字形、实际域名和二维码。

## v0.5 的指挥台和提醒

- 指挥台始终保留摄像头状态。右侧用「今日」「工位」「排行」「设置」分开日常操作、校准、比赛和偏好。新用户不开摄像头也能预览，旧用户沿用之前的设置。校准草稿点保存才替换工位。提醒里的「重新校准」只打开工位页，避免用刚判为偏离的画面覆盖基准。
- 预览只在一个屏幕上显示，7.5 秒内自动收起。预览不能启动摄像头、播放提示音、扣分或休战，真实提醒优先。正式全屏提醒覆盖所有屏幕，角落卡片不抢输入焦点。跳过和 30 分钟休战免费。5 分钟选项须二次确认，保留两端既有差异，Mac 暂停监测，Windows 只暂停弹窗。
- Windows 的打开和关闭命令表达明确意图，休眠时点关闭依然是关闭。工位、扣费和舒展奖励在副本完成写盘后才替换内存数据，换账本时清空按小时缓存。测试包括写盘失败后同一小时重试和继续得分。
- `/#preview`、`/#preview=full` 和 `/#preview=corner` 分别演示指挥台与两种提醒。复制链接只携带模式。官网用独立演示账户渲染的 `console.png`，屏幕为 960 × 704。使用 `scripts/verify-macos-share.sh` 生成 `.build/ui-dashboard.png` 后核对并更新官网和文档。用 `HONKSPINE_SMOKE_SCREENSHOTS=1 npm run smoke` 获取 Windows 对应画面。宣传动图录制网页的两次模拟恢复，避免录入个人桌面或真实房码。

## 发布前检查

先核对 Mac 包版本、Windows 包和锁文件版本、网页下载版本及发布文档。使用干净检出，避免混入缓存资源、测试截图、私有配置、玩家数据或本地模型。

```sh
python3 scripts/verify-version.py v0.5.0
python3 -m unittest -v server/test_server.py
node --test server/web.test.mjs
python3 scripts/verify-web.py
python3 scripts/verify-web.py --webkit
(cd windows && npm ci && npm test && node scripts/prepare-assets.mjs && npm run smoke)
./scripts/verify-macos-share.sh
./scripts/build-app.sh --output dist/v0.5.0
codesign --verify --strict dist/v0.5.0/HonkSpine.app
```

- 网页检查使用 Python Playwright 和 Chrome，另用 `python3 -m playwright install webkit` 准备 WebKit。安装 `opencv-python-headless` 与 `zxing-cpp` 可回扫二维码。用桌面键鼠交替和手机触摸跑完整局、分数应战、邀请、复制失败、保存和下载。检查 10 档宽度和预览中途切换、关闭、进入下载。验证没有第三方资源请求。
- Mac 检查需要 Swift 6、Python 3 和 Node.js 22。脚本使用临时数据和回环服务器，检查战报、邀请、旧版身份绑定、两地日期和 Windows 客户端跨端入房。无需打开真实摄像头。
- 在干净 Mac 上用 `ditto -c -k --sequesterRsrc --keepParent` 压缩正式应用，解压后核对架构、版本、资源及严格验签。未公证时在下载入口明确提示。
- 推送主分支后，GitHub Actions 会运行 Linux 服务、Docker 和 Windows 打包验证。Windows 需实际启动打包目录、静默安装后的应用和便携版，并核对安装版协议注册。只上传候选包到构建产物，避免 Windows 抢先发布导致官网暂时没有 Mac 下载。

## 正式分发

1. 确认工作流成功且提交号一致。下载该次 `HonkSpine-Windows`，与 Windows 作业输出的 SHA-256 比对。禁止拿旧的本地交叉构建充当正式包。
2. 在同一版本目录准备两个 EXE、Mac ZIP、通用 PNG、表情 ZIP、竖屏 MP4 和分享素材 ZIP。表情包取自对应版本服务的 `/HonkSpine-stickers.zip`。分享素材包收录五张竖图、六张表情、扫码海报、短片、横版封面、提醒动图、双端截图和纯文本文案，不放测试房码或真实战报。核验视频、海报和二维码，检查手机缩略图。用 `shasum -a 256 *.exe *.zip *.mp4 *.png > SHA256SUMS.txt` 生成清单。
3. 用已验证的提交创建同名版本标签和 GitHub Release 草稿。含清单共八份附件，逐个核对文件名、大小和 GitHub 返回的摘要。确认无误后再公开并设为最新版本。测试所有下载直链。
4. 按[服务器升级说明](../server/README.md)先备份、后切换。先在回环地址用临时库核验新程序，再上线。线上只作只读请求，检查 HTTPS、日榜、周榜、字体、分享图、表情包、手机反应赛和三个下载入口。不要提交测试昵称或分数到真实榜单。
5. 若站点异常，恢复前版程序和资源并保留新写入的数据。若包存在问题，切回上一个可用下载入口，修正版另发新补丁版本。
