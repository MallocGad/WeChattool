# WechatTools

微信消息防撤回工具，支持 macOS / Windows / Android 三端。

## 项目结构

```
WechatTools/
├── shared/          # 跨平台共享代码（存储、模型）
│   ├── db/          # SQLite 存储层
│   └── model/       # 消息数据模型
├── macos/           # macOS dylib 注入
├── windows/         # Windows DLL 注入（待实现）
├── android/         # Android Xposed 模块（待实现）
└── docs/            # 逆向笔记、版本适配记录
```

## macOS 快速开始

```bash
cd macos
make
# 关闭微信，注入 dylib
./scripts/inject.sh
# 重新打开微信
```

## 原理

拦截微信客户端处理撤回消息的方法，在消息被删除前备份到本地 SQLite 数据库，并通过系统通知提醒用户。

## 注意事项

- 仅供个人学习研究使用
- 每次微信更新可能需要重新适配
- macOS 端需要关闭 SIP 或对 WeChat 做 codesign 处理
