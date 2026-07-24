# biliSub

macOS 原生**桌面小组件 + 菜单栏**应用，用于订阅 Bilibili 直播间，开播/下播自动通知（系统通知 + 可选微信 PushPlus 推送）。**无需登录、不需要 cookie**。

## 功能

- 桌面 Widget 实时显示订阅主播的开播状态与封面
- MenuBarExtra 菜单栏面板：在播列表、订阅增删、签名剩余天数
- 开播 / 下播系统通知
- 可选 PushPlus 微信推送（开播提醒、手动推送当前状态）
- 手动粘贴直播间 URL / 房间号即可订阅，无账号风险

## 架构

两个 target 通过 App Group `group.com.bilisub.shared` 通信：

- **主 App**（`com.bilisub.app`）：菜单栏常驻，`LivePoller` 每 30s 批量轮询，写入共享快照并触发 Widget 刷新。**关闭沙盒**。
- **Widget 扩展**（`com.bilisub.app.widget`）：被动只读共享快照与封面，从不联网。**保留沙盒**（WidgetKit 要求）。

> macOS 没有后台刷新机制——主 App 必须常驻菜单栏，关闭后 Widget 会停留在最后一次快照。

## 环境要求

- macOS 14+（Widget / MenuBarExtra）
- Xcode 15+
- 一个 Apple ID（**免费个人账号即可**，无需付费开发者计划）

## 首次克隆与构建

### 1. 设置你自己的签名 Team（必读）

仓库内 `biliSub.xcodeproj` 的 `DEVELOPMENT_TEAM` **已置空**（不暴露原作者的 Apple Team ID）。直接构建会因无签名身份失败，请二选一：

- **Xcode 方式**：`Xcode → Settings → Accounts` 登录你的 Apple ID，然后在 `biliSub` 与 `biliSubWidget` 两个 target 的 **Signing & Capabilities** 里把 Team 选成你自己的（免费个人 Team 即可）。
- **命令行方式**：构建前注入环境变量，例如 `DEVELOPMENT_TEAM=你的TeamID ./build.sh`。

### 2. 配置 PushPlus token（可选，仅微信推送需要）

```bash
cp .env.example .env
# 编辑 .env，填入在 https://www.pushplus.plus/ 申请的 token
# PUSHPLUS_TOKEN=你的token
```

不配置也能正常使用，只是没有微信推送。`.env` 已被 `.gitignore` 排除，不会进版本库。`build.sh` 会在安装时把它同步到 `~/Library/Application Support/biliSub/.env`，主 App 启动时读取——热更新 token 只需改用户目录下那份副本并重启 App，无需重新构建。

### 3. 构建与自动续签

免费 Apple ID 签名 7 天过期。`build.sh`（移植自 MacDeskBar）用 `xcodebuild -allowProvisioningUpdates` 在过期前自动续签：

```bash
./build.sh                    # 交互式构建并安装到 /Applications
./build.sh --auto             # 无人值守构建（launchd 调用）
./build.sh --install-schedule # 注册 launchd 定时任务，每 6 天自动重建
./build.sh --status           # 查看下次触发时间与日志
```

日志：`~/Library/Logs/biliSub/autobuild.log`。

## Bilibili API 说明

仅用两个**无需 cookie**的公开端点（均带桌面 Safari UA + `Referer: https://live.bilibili.com/`）：

- `GET xlive/web-room/v1/index/getRoomBaseInfo` — 仅添加订阅时用，解析 `room_id → uid`
- `POST room/v1/Room/get_status_info_by_uids` — 轮询时一次批量查所有订阅

轮询间隔 ≥ 30s；遇 `code != 0` 或 HTTP 412 指数退避，上限 5 分钟。**设置 cookie 属于回退行为，请勿引入。**

## 已知限制

- 主 App 关闭后 Widget 不再更新（macOS 无 `BGAppRefreshTask`）
- 免费签名 7 天过期，依赖 `build.sh --install-schedule` 自动续签
- Widget 系统刷新预算约 40–70 次/天，不要用无关定时器强制刷新

## 隐私

- 不登录、不读取 cookie、不收集任何用户数据
- 所有数据仅本地：订阅列表在 `~/Library/Application Support/biliSub/`，直播快照与封面走 App Group
- PushPlus token 仅存于本地 `.env`，不入库

## 友情链接

- [LINUX DO](https://linux.do)
