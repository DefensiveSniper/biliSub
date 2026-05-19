#!/bin/bash
# biliSub 一键构建 / 自动续签 7 天免费签名
# 用法:
#   ./build.sh                      # 交互式构建（默认）
#   ./build.sh --auto               # 非交互构建：自动复制到 /Applications，必要时重启 app
#   ./build.sh --install-schedule   # 安装 launchd 定时任务（每 6 天自动重建一次，续签 7 天 profile）
#   ./build.sh --uninstall-schedule # 卸载定时任务
#   ./build.sh --status             # 查看定时任务状态 + 最近日志
#   ./build.sh --help               # 显示本帮助

set -e

APP_NAME="biliSub"
WIDGET_BUNDLE_ID="com.bilisub.app.widget"
LABEL="com.bilisub.autobuild"

SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="$HOME/Library/Logs/$APP_NAME"
PLIST_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"
# 6 天 = 518400s；Apple 的 7 天 profile 有 1 天缓冲
INTERVAL_SECONDS=518400

# ─────────────────────────────────────────────────────
# 定时任务管理
# ─────────────────────────────────────────────────────

install_schedule() {
    mkdir -p "$LOG_DIR" "$HOME/Library/LaunchAgents"

    cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$SCRIPT_PATH</string>
        <string>--auto</string>
    </array>
    <key>WorkingDirectory</key>
    <string>$PROJECT_DIR</string>
    <key>StartInterval</key>
    <integer>$INTERVAL_SECONDS</integer>
    <key>RunAtLoad</key>
    <false/>
    <key>StandardOutPath</key>
    <string>$LOG_DIR/autobuild.log</string>
    <key>StandardErrorPath</key>
    <string>$LOG_DIR/autobuild.log</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin</string>
        <key>HOME</key>
        <string>$HOME</string>
    </dict>
</dict>
</plist>
PLIST

    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$PLIST_PATH"

    echo "✅ 定时任务已安装（每 6 天自动重建一次）"
    echo "   Plist: $PLIST_PATH"
    echo "   日志:  $LOG_DIR/autobuild.log"
    echo ""
    echo "💡 立即触发一次测试：launchctl kickstart -k gui/$(id -u)/$LABEL"
    echo "💡 查看状态:          ./build.sh --status"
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

usage() { sed -n '2,9p' "$SCRIPT_PATH" | sed 's/^# \{0,1\}//'; }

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

# 记录运行态，构建后决定是否重启
WAS_RUNNING=false
if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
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

echo "🧹 清理旧构建文件..."
rm -rf ./build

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
