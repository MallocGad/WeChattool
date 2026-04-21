#ifndef REVOKED_MESSAGE_H
#define REVOKED_MESSAGE_H

#include <stdint.h>

// 跨平台消息模型，各端共用
typedef struct {
    int64_t msg_id;           // 消息服务端 ID
    char *chat_id;            // 会话 ID
    char *sender;             // 发送者 wxid
    char *sender_name;        // 发送者昵称
    char *content;            // 文本内容
    char *media_path;         // 媒体文件本地路径（图片/视频/文件）
    int msg_type;             // 消息类型：1=文本 3=图片 34=语音 43=视频 49=文件
    int64_t original_time;    // 原始发送时间戳（秒）
    int64_t revoke_time;      // 撤回拦截时间戳（秒）
} RevokedMessage;

// 平台标识
typedef enum {
    PLATFORM_MACOS = 0,
    PLATFORM_WINDOWS = 1,
    PLATFORM_ANDROID = 2
} Platform;

static inline const char *platform_name(Platform p) {
    switch (p) {
        case PLATFORM_MACOS:   return "macos";
        case PLATFORM_WINDOWS: return "windows";
        case PLATFORM_ANDROID: return "android";
        default:               return "unknown";
    }
}

#endif // REVOKED_MESSAGE_H
