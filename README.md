# 🦢 HonkSpine · 大鹅督察

> 一款 100% 本地视觉检测的 **macOS & Windows 跨平台摄像头坐姿桌宠小游戏**。  
> 桌面角落蹲着一只用两只活眼睛死死盯你鼠标的大鹅督察——你腰板挺直它给你攒 XP 戴皇冠，你一驼背它直接全屏红光震屏 + 中文语音暴击！

🌐 **全服实时脊柱天梯**：https://goose.crazymaxcode.com  
📦 **macOS / Windows 成品下载（免编译）**：[GitHub Releases (Latest)](https://github.com/crazyooo/HonkSpine/releases/latest)

---

## 核心特性

### 1. 活眼追视桌宠 & 互动玩法
- **30fps 活眼盯人**：大鹅两只大眼睛会实时跟着你全屏的鼠标指针滴溜溜转动，还会定时自然眨眼；一旦你进入驼背预警，两眼瞬间压低眉毛死死瞪着你。
- **摸头 & 惹毛彩蛋**：鼠标在大鹅身上来回轻撸会眯成笑眼 `^ ^` 冒粉色小爱心；双击会炸毛红温张嘴 `HONK!` 怼你；右键弹出快捷菜单，单击开关指挥台，按住拖动可放任意屏幕角落。
- **连击穿装备**：连续挺直 `5m` 戴炫酷黑墨镜、`15m` 戴黄金皇冠、`30m` 亮旋转护颈圣光环——吃一次暴击立刻震掉重攒。
- **预警拆弹 & 极限招架（`PERFECT PARRY`）**：驼背 `10~25s` 预警期大鹅头顶挂起跳动炸弹 `💣`，爆炸前开始坐直并稳住 2 秒即触发金色极限招架特效与格挡音。
- **15 秒大鹅颈椎操 QTE（+100 XP）**：三连动（任意侧歪头 → 反方向歪头 → 抬头舒展）由摄像头实时判定，连坐满 45 分钟大鹅还会主动气泡邀你做操。
- **全屏震动暴击 + 挺直充能条 + 贿赂大鹅**：触发暴击时所有连接的显示器同步铺满猩红脉冲暗角、高频震屏、Mac 触控板马达脉冲震动与中文毒舌语音；下方带 `0% → 100%` 实时挺直充能解除条，也可「花 10 XP 贿赂大鹅」换 5 分钟合法摸鱼（按 `Esc` 随时可退，面板支持切回「角落弹窗」）。
- **单机天梯 & 联机好友排行榜（支持 VPS 自托管 + 个人站网页榜）**：
  - 单机模式内置 8 位搞笑打工人影子 NPC 陪你日榜冲分，支持一键复制今日脊柱体检战报；
  - 联机模式支持接入你自己的 VPS 域名：零注册上榜、**全服日榜 / 周榜**、**6 位邀请码好友房**、**「📣 隔空嘎 TA 一下」**实时提醒好友挺直，且服务端自带公开网页版实时榜单可直接挂到个人网站！

### 2. 纯原生视觉感知 & 多屏双步标定
- **100% 本地 Apple Vision + Neural Engine**：零第三方依赖、零网络上传，仅在内存中分析人脸与上半身骨架（左右肩 + 颈部 + 脊柱中轴线），支持 **塌腰驼背 / 乌龟颈前伸 / 歪头斜靠 / 缩脖驼背 / 高低肩歪坐** 五维判定。
- **外接大屏友好（两步精准标定 + 多场景存档）**：
  - 首次打开自动进入 **3 步新手入职向导**：① 正对摄像头定人体比例尺 → ② 3 秒倒计时自然转向外接主显示屏定日常工作位 → ③ 命名保存场景（如「办公室外接大屏」「家里单屏」），换工位一键秒切；
  - 采用抗侧头透视压缩的垂直脸高比例算法，在 MacBook 与外接大屏之间转头切换都不会误判距离爆表或看副屏。
- **实时视觉调试 HUD**：指挥台左侧自带硬件 GPU 直出的 4:3 镜像取景器，叠加绿色「标准眼线/基准线」、红色「塌腰警戒线」、发光上半身骨骼连线和 4 条实时能量槽；关闭窗口自动降回后台低功耗抽帧。

### 3. 防社死 & 隐私护栏
- **零麦克风权限开会避让**：通过 CoreAudio 监听系统**所有带输入通道的音频设备**（含非默认 USB 麦克风），一旦开麦立刻调用 `stopRunning()` 释放摄像头熄灭硬件绿灯；停止后 5 秒自动恢复。
- **严格耳机白名单防外放社死**：默认「仅耳机」模式仅在确认的有线/蓝牙/USB 耳机上发声，绝不会误通过内置扬声器或 HDMI 显示器音箱外放；系统正在播放其他声音时自动静音仅留字幕。
- **不劫持 iPhone**：自动过滤 Continuity Camera（连续互通相机）。
- **不易轻易休眠**：默认拔电不休眠（可手动开启）、键鼠空闲 10 分钟才休眠、离座宽限 15 秒；锁屏、熄屏、手动闭眼（`⌥⌘E`）与开麦则立即释放摄像头。

---

## 快速安装与构建

### 方式 A：直接下载成品（推荐，支持 macOS & Windows）
- **Windows 10/11 (x64)**：前往 [Releases](https://github.com/crazyooo/HonkSpine/releases/latest) 下载 `HonkSpine-Setup-0.3.0-x64.exe`（安装包）或 `HonkSpine-Portable-0.3.0-x64.exe`（绿色免安装版），双击运行即可（100% 本地离线 MediaPipe 视觉模型，无需联网下载，画面不离本机；如遇 Windows SmartScreen 提示点击「更多信息 → 仍要运行」）。
- **macOS 14+ (Apple Silicon)**：前往 [Releases](https://github.com/crazyooo/HonkSpine/releases/latest) 下载 `HonkSpine-v0.3.0-macOS-arm64.zip`（或最新 macOS 压缩包）并解压，将 `HonkSpine.app` 拖进 `/Applications`；首次打开若提示“无法验证开发者”，执行一行放行即可双击启动：

```bash
xattr -cr /Applications/HonkSpine.app
open /Applications/HonkSpine.app
```

### 方式 B：Windows 从源码构建（Node.js 22+）
```bash
cd windows
npm ci
npm test
node scripts/prepare-assets.mjs
npm run dist:win
```
详细说明见 [`windows/README.md`](./windows/README.md)。

### 方式 C：macOS 从源码构建
环境要求：**macOS 14+**、**Swift 6 Command Line Tools**（无需完整 Xcode）、构建期 **Python 3**（离线生成大鹅贴图、WAV 音效与系统 `Tingting` 中文语音包）。

```bash
# 运行全部核心单元测试（21 项）
./scripts/build-app.sh --test

# 构建 Release 版本、生成资源与图标、组装并 ad-hoc 签名 .app
./scripts/build-app.sh

# 严格验签并启动
codesign --verify --strict dist/HonkSpine.app
open dist/HonkSpine.app
```

> 建议把 `HonkSpine.app` 放进 `/Applications` 后，在指挥台勾选「开机自启」。

---

## 联机冲榜（开箱即连）

- 客户端默认已预填公开实时榜地址 **`https://goose.crazymaxcode.com`**；
- 在指挥台右下角切到 **「联机」** → 填一个你的昵称 → 打开 **「开启联机」**，即可直接参与全服日榜 / 周榜，或创建 6 位口令好友房（如 `GOOSE-8848`）与网上的朋友 PK、隔空点「📣」提醒好友挺直；
- 摄像头画面 100% 留在本机内存，联网仅上报纯数值 XP 与姿态状态枚举。

---

## 全局快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌥⌘C` | 校准当前坐姿基准（外接大屏模式自动 3 秒倒计时就位） |
| `⌥⌘P` | 休战 30 分钟（保留连击，再按恢复） |
| `⌥⌘E` | 一键闭眼（物理释放摄像头灭绿灯，再按睁眼） |

---

## 自定义语音包（热加载）

点指挥台底部 **「语音包」** 打开目录 `~/Library/Application Support/HonkSpine/VoicePacks/`：
- 往 `crit/` 放入任意 `.mp3 / .wav / .m4a` → 自动进入暴击语音池（优先于内置语音，LRU 防复读）
- 往 `praise/` 放入音频 → 自动进入纠偏夸奖语音池
- **文件名（去掉后缀）会自动作为弹窗字幕展示**，零配置文件。

---

## 本地数据文件

- `~/Library/Application Support/HonkSpine/stats.json`：每日 XP、精确分钟槽、连击与招架统计（带文件锁合并，防多实例覆盖）
- `~/Library/Application Support/HonkSpine/scenes.json`：多工位场景存档
- `~/Library/Application Support/HonkSpine/VoicePacks/`：自定义热加载语音包

---

## 联机排行榜与 VPS 部署

仓库内置零外部依赖的联机服务端与公开网页榜（见 [`server/README.md`](./server/README.md)）：

```bash
cd server
docker compose up -d --build
```

用 Caddy/Nginx 把你的个人域名（如 `https://goose.yourdomain.com`）反代到 `127.0.0.1:8787` 后：
- 浏览器访问该域名即可查看实时全服/好友房脊柱天梯网页；
- 在 HonkSpine 客户端切到 **「🌐 联机」** 填入域名与昵称，即可与互联网上的朋友同榜竞技、建房 PK 和隔空嘎好友。

## 架构概览

```text
HonkSpine/
├── Package.swift
├── Sources/
│   ├── HonkSpineCore/        # 纯逻辑与可测模块：几何算法、双基准状态机、统计账本、天梯与战报
│   └── HonkSpineApp/         # macOS 原生应用：Vision 人脸+骨架、CoreAudio 守卫、活眼桌宠、指挥台、全屏暴击与联机同步
├── Tests/HonkSpineCoreTests/ # macOS 核心算法与状态机单元测试
├── windows/                  # Windows 客户端（Electron + 本地离线 MediaPipe 视觉 + 与 macOS 同源核心规则与联机协议）
├── .github/workflows/        # GitHub Actions 自动构建并发布 Windows Setup + Portable .exe
├── server/                   # VPS 自托管联机后端（Python 3 + SQLite + 公开实时网页榜 + Docker）
└── scripts/                  # macOS 离线贴图/音效/语音/ICNS 生成与 Release 打包脚本
```

## 更新日志（Changelog）

### v0.3.0
- 🪟 **正式推出 Windows 版客户端**（`Setup` 安装包 + `Portable` 绿色免安装版，GitHub Actions `windows-latest` 自动构建）：
  - 基于 Electron + **100% 本地离线 MediaPipe**（WASM 与 `.task` 模型全部内置，零云端推理），支持活眼追视透明桌宠、实时 HUD 骨架调试、双视角工位存档、预警拆弹 & 极限招架、15 秒颈椎操（+100 XP）、全屏多屏红光暴击 + 贿赂大鹅、系统托盘 & 开机自启；
  - 共享 `https://goose.crazymaxcode.com` 全服天梯、好友房与「📣 隔空嘎 TA 一下」，macOS 与 Windows 朋友可跨平台同房 PK！
- 🌐 **官网与落地页升级**：更新双端下载入口、暗夜视觉优化与全服实时天梯展示。

### v0.2.0
- 🌐 **全服 & 好友联机排行榜上线**（默认接入 `https://goose.crazymaxcode.com`）：支持全服日/周榜、6 位邀请码好友房、「📣 隔空嘎 TA 一下」远程提醒、以及自带的公开实时网页榜 + VPS 自托管 Docker 方案。
- 🦢 **活眼追视桌宠大鹅**：30fps 实时跟随全屏鼠标转动眼球 + 自然眨眼，支持轻撸冒爱心、双击炸毛、右键快捷菜单，连击 5m/15m/30m 解锁墨镜/皇冠/圣光环。
- 🧘 **游戏化互动闭环**：预警炸弹倒计时 & 极限招架（`PERFECT PARRY`）、15 秒颈椎操 QTE（+100 XP & 45 分钟久坐自动邀约）、全屏震动暴击 + 挺直充能解除条 + 花 10 XP 贿赂大鹅、单机 NPC 天梯与一键复制今日战报。
- 🖥️ **多屏双步标定 & 多场景存档**：支持 3 步新手向导、正对镜头 + 外接大屏双步标定、多工位场景一键切换、抗侧头透视压缩的脸高缩放算法与 Apple Vision 上半身骨架追踪。
- 🛡️ **系统护栏加固**：放宽休眠门槛（默认拔电不休眠、键鼠 10 分钟空闲、离座 15 秒）；非默认 USB 麦开会释放摄像头灭灯、耳机白名单防外放社死、原生开机自启与专属 `AppIcon.icns`。

## License

[MIT](./LICENSE)
