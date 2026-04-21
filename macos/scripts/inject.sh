#!/bin/bash
# WechatTools macOS 注入脚本
# 将 dylib 注入到微信应用中

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
DYLIB_PATH="$PROJECT_DIR/build/WechatAntiRevoke.dylib"
WECHAT_APP="/Applications/WeChat.app"
WECHAT_BIN="$WECHAT_APP/Contents/MacOS/WeChat"
WECHAT_BIN_BACKUP="$WECHAT_BIN.bak"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo "=============================="
echo " WechatTools macOS 注入工具"
echo "=============================="

# 检查 dylib 是否已构建
if [ ! -f "$DYLIB_PATH" ]; then
    echo -e "${RED}❌ dylib 未找到，请先运行 make${NC}"
    echo "   cd $PROJECT_DIR && make"
    exit 1
fi

# 检查微信是否安装
if [ ! -d "$WECHAT_APP" ]; then
    echo -e "${RED}❌ 未找到微信应用: $WECHAT_APP${NC}"
    exit 1
fi

# 检查 insert_dylib 工具
if ! command -v insert_dylib &> /dev/null; then
    echo -e "${YELLOW}⚠️  未找到 insert_dylib，尝试安装...${NC}"
    if command -v brew &> /dev/null; then
        brew install insert_dylib 2>/dev/null || {
            echo -e "${YELLOW}brew 安装失败，尝试从源码编译...${NC}"
            TEMP_DIR=$(mktemp -d)
            git clone https://github.com/tyilo/insert_dylib.git "$TEMP_DIR/insert_dylib"
            cd "$TEMP_DIR/insert_dylib"
            xcodebuild -project insert_dylib.xcodeproj -configuration Release
            cp build/Release/insert_dylib /usr/local/bin/
            cd -
            rm -rf "$TEMP_DIR"
        }
    else
        echo -e "${RED}❌ 请先安装 insert_dylib:${NC}"
        echo "   git clone https://github.com/tyilo/insert_dylib.git"
        echo "   cd insert_dylib && xcodebuild"
        exit 1
    fi
fi

# 关闭微信
echo ""
echo -e "${YELLOW}正在关闭微信...${NC}"
pkill -x WeChat 2>/dev/null || true
sleep 1

# 备份原始二进制
if [ ! -f "$WECHAT_BIN_BACKUP" ]; then
    echo "备份原始微信二进制..."
    sudo cp "$WECHAT_BIN" "$WECHAT_BIN_BACKUP"
    echo -e "${GREEN}✅ 备份完成: $WECHAT_BIN_BACKUP${NC}"
else
    echo "已有备份，跳过"
fi

# 复制 dylib 到微信目录
DYLIB_DEST="$WECHAT_APP/Contents/MacOS/WechatAntiRevoke.dylib"
echo "复制 dylib..."
sudo cp "$DYLIB_PATH" "$DYLIB_DEST"

# 注入
echo "注入 dylib..."
sudo insert_dylib --inplace --all-yes \
    "@executable_path/WechatAntiRevoke.dylib" \
    "$WECHAT_BIN"

# 重新签名（绕过代码签名校验）
echo "重新签名..."
sudo codesign --force --deep --sign - "$WECHAT_APP"

echo ""
echo -e "${GREEN}=============================="
echo " ✅ 注入完成！"
echo "==============================${NC}"
echo ""
echo "现在可以打开微信了。"
echo "撤回的消息会保存到: ~/Library/Application Support/WechatTools/revoked.db"
echo ""
echo "恢复原始微信: ./scripts/restore.sh"

# 询问是否立即打开
read -p "是否立即打开微信？[Y/n] " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]] || [[ -z $REPLY ]]; then
    open "$WECHAT_APP"
fi
