# WechatTools

微信消息防撤回工具。当前已实现 macOS 端，Windows / Android 目录规划保留，后续可按同一套共享模型和存储层扩展。

> 仅供个人学习和逆向研究使用。微信客户端更新后，hook 类名、方法名或消息字段可能需要重新适配。

## 功能

- 拦截微信 macOS 客户端的撤回消息处理流程
- 优先通过撤回 XML 中的 `session` 和 `newmsgid` 反查微信内部原消息
- 反查失败时退回运行期消息缓存
- 将撤回记录保存到本地 SQLite 数据库
- 尝试向聊天窗口插入一条本地防撤回提示
- 通过 macOS 系统通知提醒
- 提供命令行查看器查询已保存记录
- 提供 macOS 控制应用一键启用、关闭、重启和查看状态

## 项目结构

```text
WechatTools/
├── shared/
│   ├── db/              # 跨平台 SQLite 存储层
│   └── model/           # 跨平台消息模型
├── macos/
│   ├── src/
│   │   ├── tweak.m      # macOS hook 核心逻辑
│   │   ├── notify.m     # macOS 系统通知
│   │   ├── viewer.c     # 撤回记录 CLI 查看器
│   │   └── control_app.m # macOS 控制应用
│   ├── scripts/
│   │   ├── wechattools.sh # 启停控制脚本
│   │   ├── inject.sh      # 旧版注入脚本
│   │   └── restore.sh     # 旧版恢复脚本
│   └── Makefile
├── docs/                # 逆向适配笔记
├── windows/             # 预留：Windows DLL 注入
└── android/             # 预留：Android Xposed 模块
```

## 技术架构

macOS 端由三层组成：

1. 注入层

   控制应用或 `scripts/wechattools.sh start` 会构建 `WechatAntiRevoke.dylib`，备份微信可执行文件，然后用 `insert_dylib` 将 dylib 注入到 `/Applications/WeChat.app/Contents/MacOS/WeChat`，最后重新签名微信应用。

2. Hook 层

   `macos/src/tweak.m` 在 dylib 加载时执行 constructor，通过 Objective-C Runtime 查找并替换微信内部方法。当前优先尝试 hook：

   - `FFProcessReqsvrZZ - FFToNameFavChatZZ:sessionMsgList:`
   - `MessageService - FFToNameFavChatZZ:sessionMsgList:`
   - `MessageService - FFToNameFavChatZZ:`
   - `MessageService - onRevokeMsg:`
   - `MessageService / CMessageMgr - AddMsg:msgData:` 等消息入口作为兜底

3. 数据层

   撤回事件触发后，程序解析 XML 中的 `session` 和 `newmsgid`，优先调用微信内部服务：

   ```text
   MMServiceCenter -> getService(MessageService / FFProcessReqsvrZZ)
                   -> GetMsgData:svrId:
   ```

   查到原消息后提取内容、发送者、会话、消息类型和时间，写入 SQLite。数据库默认位置：

   ```text
   ~/Library/Application Support/WechatTools/revoked.db
   ```

4. 控制层

   `macos/src/control_app.m` 构建为 `build/WechatTools.app`。应用界面提供启用、关闭、重启、状态和查看记录按钮；启用/关闭需要管理员授权，底层仍调用 `wechattools.sh`，避免 GUI 和脚本维护两套逻辑。发布包会把脚本、dylib 和查看器放进 App bundle 的 `Contents/Resources`，用户下载后不需要保留源码目录。

## macOS 使用步骤

### 下载版使用

从 GitHub Releases 下载 `WechatTools-macos.zip` 后：

1. 解压 zip
2. 双击打开 `WechatTools.app`
3. 点击 `启用` 或 `关闭`
4. 按系统提示输入管理员密码

下载版已经内置 `insert_dylib`、防撤回 dylib、记录查看器和控制脚本，不需要安装 Homebrew，也不需要保留源码目录。

如果 macOS 提示应用来自未知开发者，可以在系统设置的“隐私与安全性”中允许打开，或在终端执行：

```bash
xattr -dr com.apple.quarantine /path/to/WechatTools.app
```

### 源码版使用

开发或自行构建时，需要本机具备：

- Xcode Command Line Tools
- `insert_dylib`
- 可被重新签名的微信客户端

安装 Xcode Command Line Tools：

```bash
xcode-select --install
```

构建控制应用：

```bash
cd macos
make
```

构建完成后会生成：

```text
macos/build/WechatTools.app
```

打开应用：

```bash
open build/WechatTools.app
```

在应用里点击：

- `启用`：构建并注入防撤回插件
- `关闭`：停止防撤回并恢复微信原始可执行文件
- `重启`：先关闭再启用
- `状态`：查看当前是否已启用
- `查看记录`：查看本地 SQLite 中保存的撤回记录

启用或关闭时，系统会弹出管理员授权窗口。授权后应用会自动执行：

- 关闭正在运行的微信
- 备份或恢复微信可执行文件
- 注入或删除 `WechatAntiRevoke.dylib`
- 重新签名微信
- 启用后重新打开微信

### 发布下载包

维护者发布版本时执行：

```bash
cd macos
make package
```

生成文件：

```text
macos/build/WechatTools-macos.zip
```

把这个 zip 上传到 GitHub Releases 即可。zip 内包含：

- `WechatTools.app`
- `WechatAntiRevoke.dylib`
- `wechat-revoke-viewer`
- `wechattools.sh`
- `insert_dylib`

`make package` 会在构建时自动获取并编译 `insert_dylib`。如果已经有本地 helper，也可以指定路径：

```bash
make package INSERT_DYLIB=/path/to/insert_dylib
```

### 命令行用法

如果不使用控制应用，也可以直接执行脚本：

```bash
cd macos
./scripts/wechattools.sh start
```

脚本会执行：

- 构建 `build/WechatAntiRevoke.dylib`
- 构建 `build/wechat-revoke-viewer`
- 关闭正在运行的微信
- 备份微信可执行文件为 `WeChat.wechattools.bak`
- 注入 dylib
- 重新签名微信
- 重新打开微信

查看状态：

```bash
./scripts/wechattools.sh status
```

查看撤回记录：

```bash
./scripts/wechattools.sh view
```

查看最近 50 条：

```bash
./scripts/wechattools.sh view -n 50
```

搜索关键词：

```bash
./scripts/wechattools.sh view -s 关键词
```

按会话筛选：

```bash
./scripts/wechattools.sh view -c wxid_xxx
```

停止防撤回：

```bash
./scripts/wechattools.sh stop
```

脚本会关闭微信、恢复备份的原始可执行文件、删除注入的 dylib，并重新签名微信。

重启防撤回：

```bash
./scripts/wechattools.sh restart
```

## 常用命令

```bash
cd macos
make                              # 构建 dylib、查看器和控制应用
make package                      # 生成可下载 zip 包
open build/WechatTools.app         # 打开一键控制应用
./scripts/wechattools.sh build     # 构建 dylib 和查看器
./scripts/wechattools.sh start     # 开启
./scripts/wechattools.sh stop      # 停止
./scripts/wechattools.sh restart   # 重启
./scripts/wechattools.sh status    # 查看状态
./scripts/wechattools.sh view      # 查看撤回记录
```

## 版本适配

微信更新后，如果防撤回失效，通常需要重新确认 hook 目标。适配记录和排查方法见：

```text
docs/REVERSE_NOTES.md
```

重点关注：

- 撤回消息处理方法是否仍是 `onRevokeMsg:` / `FFToNameFavChatZZ...`
- `MessageService` 或 `FFProcessReqsvrZZ` 类名是否变化
- `GetMsgData:svrId:` 是否仍可用
- `MessageData` 的字段和方法是否变化

## 注意事项

- macOS 端可能需要关闭 SIP，或确保微信可被本地重新签名
- 安装、停止过程会修改 `/Applications/WeChat.app`，需要 `sudo`
- 每次微信更新后，建议先执行 `stop` 恢复，再重新 `start`
- 已保存的撤回记录不会因为 `stop` 被删除
- 当前实现依赖微信 macOS 客户端内部 Objective-C 类和 selector，不保证跨版本稳定
