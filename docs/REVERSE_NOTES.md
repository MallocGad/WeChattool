# 逆向适配笔记

每次微信更新后，需要重新确认 hook 目标。记录在此方便追踪。

## macOS 版本适配

| 微信版本 | 目标类 | 目标方法 | 状态 |
|---------|--------|---------|------|
| (待填写) | | | |

### 如何找到目标方法

1. 用 Hopper / IDA 打开 `/Applications/WeChat.app/Contents/MacOS/WeChat`
2. 搜索字符串 `revokemsg` 或 `RevokeMsg`
3. 找到引用该字符串的方法，通常在 `MessageService` 或 `CMessageMgr` 类中
4. 确认方法签名，更新 `tweak.m` 中的 `targetClasses` 和 `targetSelectors`

### 快速定位脚本

```bash
# 导出微信所有 ObjC 类和方法
class-dump /Applications/WeChat.app/Contents/MacOS/WeChat > wechat_headers.h

# 搜索撤回相关
grep -i "revoke\|recall\|withdraw" wechat_headers.h

# 搜索消息处理相关
grep -i "AddMsg\|addMsg\|onMsg\|handleMsg" wechat_headers.h
```

### class-dump 安装

```bash
brew install class-dump
# 或
# https://github.com/nygard/class-dump
```

## Windows 版本适配

| 微信版本 | WeChatWin.dll 偏移 | 状态 |
|---------|-------------------|------|
| (待填写) | | |

## Android 版本适配

| 微信版本 | 目标类（混淆后） | 目标方法 | 状态 |
|---------|----------------|---------|------|
| (待填写) | | | |
