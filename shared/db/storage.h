#ifndef STORAGE_H
#define STORAGE_H

#include "../model/message.h"

// 初始化数据库，path 为 SQLite 文件路径，传 NULL 使用默认路径
// 默认路径: ~/Library/Application Support/WechatTools/revoked.db (macOS)
int storage_init(const char *path);

// 保存一条被撤回的消息
int storage_save(const RevokedMessage *msg, Platform platform);

// 关闭数据库
void storage_close(void);

#endif // STORAGE_H
