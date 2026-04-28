#!/bin/bash
# WechatTools macOS 控制脚本
# 用法: ./scripts/wechattools.sh start|stop|restart|status|build|view

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DYLIB_NAME="WechatAntiRevoke.dylib"

if [ -d "$SCRIPT_DIR/../MacOS" ] && [ -f "$SCRIPT_DIR/$DYLIB_NAME" ]; then
    RUN_MODE="bundle"
    PROJECT_DIR=""
    DYLIB_PATH="$SCRIPT_DIR/$DYLIB_NAME"
    VIEWER_PATH="$SCRIPT_DIR/wechat-revoke-viewer"
else
    RUN_MODE="source"
    PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
    DYLIB_PATH="$PROJECT_DIR/build/$DYLIB_NAME"
    VIEWER_PATH="$PROJECT_DIR/build/wechat-revoke-viewer"
fi

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

find_wechat_app() {
    if [ -n "${WECHAT_APP:-}" ] && [ -d "$WECHAT_APP" ]; then
        echo "$WECHAT_APP"
        return 0
    fi

    if [ -d "/Applications/WeChat.app" ]; then
        echo "/Applications/WeChat.app"
        return 0
    fi

    if [ -d "/Applications/微信.app" ]; then
        echo "/Applications/微信.app"
        return 0
    fi

    return 1
}

wechat_paths() {
    WECHAT_APP_PATH="$(find_wechat_app)" || {
        echo -e "${RED}未找到微信应用，可用 WECHAT_APP=/path/to/WeChat.app 指定路径${NC}" >&2
        exit 1
    }
    WECHAT_BIN="$WECHAT_APP_PATH/Contents/MacOS/WeChat"
    WECHAT_BIN_BACKUP="$WECHAT_BIN.wechattools.bak"
    DYLIB_DEST="$WECHAT_APP_PATH/Contents/MacOS/$DYLIB_NAME"
}

find_insert_dylib() {
    if [ -n "${INSERT_DYLIB:-}" ] && [ -x "$INSERT_DYLIB" ]; then
        echo "$INSERT_DYLIB"
        return 0
    fi

    if command -v insert_dylib >/dev/null 2>&1; then
        command -v insert_dylib
        return 0
    fi

    if [ "$RUN_MODE" = "source" ] && [ -x "$PROJECT_DIR/insert_dylib" ]; then
        echo "$PROJECT_DIR/insert_dylib"
        return 0
    fi

    if [ -x "$SCRIPT_DIR/insert_dylib" ]; then
        echo "$SCRIPT_DIR/insert_dylib"
        return 0
    fi

    if [ -x "/opt/homebrew/bin/insert_dylib" ]; then
        echo "/opt/homebrew/bin/insert_dylib"
        return 0
    fi

    if [ -x "/usr/local/bin/insert_dylib" ]; then
        echo "/usr/local/bin/insert_dylib"
        return 0
    fi

    return 1
}

build_all() {
    if [ "$RUN_MODE" = "source" ]; then
        make -C "$PROJECT_DIR" core
        return 0
    fi

    if [ ! -f "$DYLIB_PATH" ]; then
        echo -e "${RED}下载包缺少 $DYLIB_NAME${NC}" >&2
        exit 1
    fi
    if [ ! -x "$VIEWER_PATH" ]; then
        echo -e "${YELLOW}下载包缺少查看器，查看记录功能不可用${NC}" >&2
    fi
}

stop_wechat() {
    pkill -x WeChat 2>/dev/null || true
    sleep 1
}

is_enabled() {
    [ -f "$WECHAT_BIN_BACKUP" ] && [ -f "$DYLIB_DEST" ]
}

status() {
    wechat_paths
    echo "微信路径: $WECHAT_APP_PATH"
    if is_enabled; then
        echo -e "状态: ${GREEN}已开启${NC}"
    else
        echo -e "状态: ${YELLOW}未开启${NC}"
    fi
    echo "数据库: $HOME/Library/Application Support/WechatTools/revoked.db"
}

start() {
    wechat_paths
    build_all

    if [ ! -f "$DYLIB_PATH" ]; then
        echo -e "${RED}未找到 dylib: $DYLIB_PATH${NC}" >&2
        exit 1
    fi

    INSERT_DYLIB_BIN="$(find_insert_dylib)" || {
        echo -e "${RED}未找到 insert_dylib，请先安装或设置 INSERT_DYLIB=/path/to/insert_dylib${NC}" >&2
        exit 1
    }

    stop_wechat

    if is_enabled; then
        echo -e "${YELLOW}WechatTools 已开启，刷新 dylib 并重新签名${NC}"
        sudo cp "$DYLIB_PATH" "$DYLIB_DEST"
        sudo codesign --force --deep --sign - "$WECHAT_APP_PATH"
        open "$WECHAT_APP_PATH"
        return 0
    fi

    echo "备份微信可执行文件..."
    sudo cp "$WECHAT_BIN" "$WECHAT_BIN_BACKUP"

    echo "复制 dylib..."
    sudo cp "$DYLIB_PATH" "$DYLIB_DEST"

    echo "注入 dylib..."
    sudo "$INSERT_DYLIB_BIN" --all-yes \
        "@executable_path/$DYLIB_NAME" \
        "$WECHAT_BIN_BACKUP" \
        "$WECHAT_BIN"

    echo "重新签名..."
    sudo codesign --force --deep --sign - "$WECHAT_APP_PATH"

    echo -e "${GREEN}WechatTools 已开启${NC}"
    open "$WECHAT_APP_PATH"
}

stop() {
    wechat_paths
    stop_wechat

    if [ ! -f "$WECHAT_BIN_BACKUP" ]; then
        echo -e "${YELLOW}未找到备份文件，WechatTools 可能未开启${NC}"
        return 0
    fi

    echo "恢复微信可执行文件..."
    sudo cp "$WECHAT_BIN_BACKUP" "$WECHAT_BIN"
    sudo rm -f "$WECHAT_BIN_BACKUP"

    if [ -f "$DYLIB_DEST" ]; then
        echo "删除 dylib..."
        sudo rm -f "$DYLIB_DEST"
    fi

    echo "重新签名..."
    sudo codesign --force --deep --sign - "$WECHAT_APP_PATH"

    echo -e "${GREEN}WechatTools 已停止${NC}"
}

view_records() {
    build_all
    if [ ! -x "$VIEWER_PATH" ]; then
        echo -e "${RED}未找到查看器: $VIEWER_PATH${NC}" >&2
        exit 1
    fi
    "$VIEWER_PATH" "$@"
}

usage() {
    echo "用法: $0 start|stop|restart|status|build|view [viewer options]"
    echo "  start    构建并开启防撤回"
    echo "  stop     停止防撤回并恢复微信原始可执行文件"
    echo "  restart  先停止再开启"
    echo "  status   查看当前开启状态"
    echo "  build    仅构建 dylib 和查看器"
    echo "  view     查看撤回记录，后续参数透传给 wechat-revoke-viewer"
}

cmd="${1:-status}"
case "$cmd" in
    start)
        start
        ;;
    stop)
        stop
        ;;
    restart)
        stop
        start
        ;;
    status)
        status
        ;;
    build)
        build_all
        ;;
    view)
        shift
        view_records "$@"
        ;;
    -h|--help|help)
        usage
        ;;
    *)
        usage
        exit 1
        ;;
esac
