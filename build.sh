#!/bin/bash
# biliSub 一键构建 / 自动续签 7 天免费签名
# 续签由 App 内 AutoRenewalScheduler 在运行期间自动触发（签名签发满 1 天即重建），
# 不再使用 launchd 定时任务。
# 用法:
#   ./build.sh                      # 交互式构建（默认）
#   ./build.sh --auto               # 非交互构建：构建成功后替换 /Applications 并重启 app
#   ./build.sh --uninstall-schedule # 卸载历史遗留的 launchd 定时任务
#   ./build.sh --status             # 查看最近构建日志
#   ./build.sh --help               # 显示本帮助

set -e

APP_NAME="biliSub"
WIDGET_BUNDLE_ID="com.bilisub.app.widget"
LABEL="com.bilisub.autobuild"

SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="$HOME/Library/Logs/$APP_NAME"
PLIST_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"

# ─────────────────────────────────────────────────────
# 定时任务管理（已废弃，仅保留清理入口）
# ─────────────────────────────────────────────────────

install_schedule() {
    echo "⚠️  --install-schedule 已废弃：续签由 App 运行期间自动触发（AutoRenewalScheduler），"
    echo "   无需 launchd 定时任务；App 启动时还会自动卸载旧任务，装了也会被移除。"
    exit 1
}

uninstall_schedule() {
    if launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null; then
        echo "✅ 已卸载运行中的定时任务"
    fi
    if [ -f "$PLIST_PATH" ]; then
        rm -f "$PLIST_PATH"
        echo "✅ 已删除 $PLIST_PATH"
    else
        echo "ℹ️  未安装定时任务，无需卸载"
    fi
}

schedule_status() {
    echo "📄 Plist: $([ -f "$PLIST_PATH" ] && echo "$PLIST_PATH" || echo "(未安装)")"
    if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
        echo "🟢 launchd: 已加载"
        launchctl print "gui/$(id -u)/$LABEL" 2>/dev/null \
            | grep -E "^\s*(state|last exit code|runs|next start)" || true
    else
        echo "⚪ launchd: 未加载"
    fi
    if [ -f "$LOG_DIR/autobuild.log" ]; then
        echo ""
        echo "📜 最近日志（末 30 行）:"
        echo "─────────────────────────────"
        tail -30 "$LOG_DIR/autobuild.log"
    fi
}

usage() { sed -n '2,10p' "$SCRIPT_PATH" | sed 's/^# \{0,1\}//'; }

# ─────────────────────────────────────────────────────
# 参数解析
# ─────────────────────────────────────────────────────

AUTO_MODE=false
case "${1:-}" in
    --auto)                AUTO_MODE=true ;;
    --install-schedule)    install_schedule; exit 0 ;;
    --uninstall-schedule)  uninstall_schedule; exit 0 ;;
    --status)              schedule_status; exit 0 ;;
    --help|-h)             usage; exit 0 ;;
    "")                    ;;
    *)
        echo "❌ 未知参数: $1"
        echo "运行 $SCRIPT_PATH --help 查看用法"
        exit 1
        ;;
esac

cd "$PROJECT_DIR"

# ─────────────────────────────────────────────────────
# 构建流程
# ─────────────────────────────────────────────────────

# 并发锁：App 自动触发和手动执行可能撞车，同一时刻只允许一个构建
LOCK_DIR="/tmp/.bilisub-build.lock"
if [ -d "$LOCK_DIR" ] && [ -n "$(find "$LOCK_DIR" -maxdepth 0 -mmin +30 2>/dev/null)" ]; then
    rmdir "$LOCK_DIR" 2>/dev/null || true   # 构建进程被强杀时会残留陈旧锁
fi
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    echo "⏳ 已有另一个构建在进行，跳过本次"
    exit 0
fi
trap 'rmdir "$LOCK_DIR" 2>/dev/null' EXIT

if [ "$AUTO_MODE" = true ]; then
    echo ""
    echo "═══════════════════════════════════════════════"
    echo "🤖 自动构建启动：$(date '+%Y-%m-%d %H:%M:%S')"
    echo "═══════════════════════════════════════════════"
fi

echo "🔨 开始构建 $APP_NAME ..."

if ! command -v xcodebuild &> /dev/null; then
    echo "❌ 未找到 xcodebuild，请先安装 Xcode"
    exit 1
fi

if security find-identity -v -p codesigning 2>/dev/null | grep -q "0 valid identities found"; then
    echo "❌ 未检测到可用的 Apple Development 签名证书"
    echo "   Widget + App Group 需要开发签名，请先在 Xcode -> Settings -> Accounts 登录 Apple ID"
    exit 1
fi

echo "🧹 清理旧构建文件..."
rm -rf ./build

# 删除本项目缓存超过 1 天的 team profile，强制签发全新 7 天 profile；
# 否则 -allowProvisioningUpdates 会复用未过期的缓存，装进去的可能只剩两三天寿命。
# 刚下载不久的（-mtime 不满 1 天）保留复用：删掉分钟级新鲜的 profile 会触发
# Apple 服务端重签与构建规划的错位，导致 "Build input file cannot be found" 一次性失败
PROFILE_CACHE="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
if [ -d "$PROFILE_CACHE" ]; then
    find "$PROFILE_CACHE" -name "*.provisionprofile" -mtime +1 2>/dev/null | while read -r profile; do
        if security cms -D -i "$profile" 2>/dev/null | grep -q "com.bilisub."; then
            rm -f "$profile"
        fi
    done
fi

# 先构建、成功后才停进程替换安装——构建失败时正在运行的 App 不受影响
echo "⚙️  编译中（Release 模式）..."
xcodebuild -project "${APP_NAME}.xcodeproj" \
           -scheme "$APP_NAME" \
           -configuration Release \
           -derivedDataPath ./build \
           -allowProvisioningUpdates \
           -quiet \
           build

APP_PATH="./build/Build/Products/Release/${APP_NAME}.app"

if [ ! -d "$APP_PATH" ]; then
    echo "❌ 构建失败，未找到 .app 文件"
    exit 1
fi

echo "✅ 构建成功：$APP_PATH"

if [ "$AUTO_MODE" = true ]; then
    DO_INSTALL=true
else
    read -p "📦 是否将 ${APP_NAME}.app 复制到 /Applications？(y/N) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        DO_INSTALL=true
    else
        DO_INSTALL=false
    fi
fi

if [ "$DO_INSTALL" = true ]; then
    # 记录运行态，安装完成后决定是否重启。
    # -a 不可省：AutoRenewalScheduler 从 app 内部 spawn 本脚本，此时 app 是 pgrep 的祖先进程，
    # 而 pgrep 默认排除自身及全部祖先 —— 漏掉 -a 会把「运行中的 app 自己触发的续签」判成未运行，
    # 于是下面的 killall 杀掉 app 却不再拉起，轮询静默停摆。
    WAS_RUNNING=false
    if pgrep -ax "$APP_NAME" >/dev/null 2>&1; then
        WAS_RUNNING=true
    fi

    echo "🛑 停止旧进程..."
    killall "$APP_NAME" 2>/dev/null || true
    killall "${APP_NAME}Widget" 2>/dev/null || true

    echo "🧹 清理旧 Widget 注册..."
    pluginkit -mD -p com.apple.widgetkit-extension 2>/dev/null \
        | grep "$WIDGET_BUNDLE_ID" \
        | grep -oE '/[^ ]+\.appex' \
        | while read -r appex_path; do
            if [ -e "$appex_path" ]; then
                pluginkit -r "$appex_path" 2>/dev/null && \
                    echo "   已注销: $(basename "$(dirname "$(dirname "$(dirname "$appex_path")")")")"
            fi
        done

    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP_PATH" /Applications/
    echo "✅ 已安装到 /Applications/${APP_NAME}.app"

    # 同步 repo 根的 .env 到主 App 可读的用户目录（主 App 已禁用沙盒，可直接读）。
    # 这样 token 等环境变量不进入 .app bundle，不破坏 codesign；编辑 .env 后只需重启 app 即可。
    ENV_SOURCE="${PROJECT_DIR}/.env"
    ENV_DEST_DIR="${HOME}/Library/Application Support/${APP_NAME}"
    ENV_DEST="${ENV_DEST_DIR}/.env"
    if [ -f "$ENV_SOURCE" ]; then
        mkdir -p "$ENV_DEST_DIR"
        cp "$ENV_SOURCE" "$ENV_DEST"
        chmod 600 "$ENV_DEST"
        echo "🔐 已同步 .env → ${ENV_DEST}"
    else
        echo "⚠️  未找到 ${ENV_SOURCE}，跳过 .env 同步（可复制 .env.example 为 .env 并填值）"
    fi

    pluginkit -a "/Applications/${APP_NAME}.app/Contents/PlugIns/${APP_NAME}Widget.appex" 2>/dev/null
    killall NotificationCenter 2>/dev/null || true

    if [ "$AUTO_MODE" = true ]; then
        if [ "$WAS_RUNNING" = true ]; then
            echo "🚀 检测到 app 之前在运行，自动重启..."
            open "/Applications/${APP_NAME}.app"
        else
            echo "ℹ️  app 之前未运行，不会自动启动"
        fi
    else
        echo "🚀 现在可以从 Launchpad 或 Spotlight 启动 $APP_NAME"
    fi
else
    echo "📁 App 位于：$(pwd)/$APP_PATH"
fi

echo ""
echo "完成！"
