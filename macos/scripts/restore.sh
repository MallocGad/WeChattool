#!/bin/bash
# WechatTools macOS 恢复脚本
# 移除注入，恢复原始微信

set -e

WECHAT_APP="/Applications/WeChat.app"
WECHAT_BIN="$WECHAT_APP/Contents/MacOS/WeChat"
WECHAT_BIN_BACKUP="$WECHAT_BIN.bak"
DYLIB_DEST="$WECHAT_APP/Contents/MacOS/WechatAntiRevoke.dylib"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo "=============================="
echo " WechatTools macOS 恢复工具"
echo "=============================="

# 关闭微信
echo -e "${YELLOW}正在关闭微信...${NC}"
pkill -x WeChat 2>/dev/null || true
sleep 1

# 恢复备份
if [ -f "$WECHAT_BIN_BACKUP" ]; then
    echo "恢复原始二进制..."
    sudo cp "$WECHAT_BIN_BACKUP" "$WECHAT_BIN"
    sudo rm "$WECHAT_BIN_BACKUP"
    echo -e "${GREEN}✅ 已恢复原始微信${NC}"
else
    echo -e "${RED}❌ 未找到备份文件: $WECHAT_BIN_BACKUP${NC}"
    echo "微信可能未被注入，或备份已被删除"
    exit 1
fi

# 删除注入的 dylib
if [ -f "$DYLIB_DEST" ]; then
    sudo rm "$DYLIB_DEST"
    echo "已删除注入的 dylib"
fi

# 重新签名
echo "重新签名..."
sudo codesign --force --deep --sign - "$WECHAT_APP"

echo ""
echo -e "${GREEN}=============================="
echo " ✅ 恢复完成！"
echo "==============================${NC}"
echo ""
echo "注意：已保存的撤回记录仍在:"
echo "  ~/Library/Application Support/WechatTools/revoked.db"

read -p "是否立即打开微信？[Y/n] " -n 1 -r
echo
if [[ $REPLY =~ ^[Yy]$ ]] || [[ -z $REPLY ]]; then
    open "$WECHAT_APP"
fi
