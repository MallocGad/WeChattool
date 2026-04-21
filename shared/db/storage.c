#include "storage.h"
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/stat.h>

static sqlite3 *db = NULL;

static const char *CREATE_TABLE_SQL =
    "CREATE TABLE IF NOT EXISTS revoked_messages ("
    "  id INTEGER PRIMARY KEY AUTOINCREMENT,"
    "  platform TEXT NOT NULL,"
    "  msg_id INTEGER,"
    "  chat_id TEXT NOT NULL,"
    "  sender TEXT,"
    "  sender_name TEXT,"
    "  content TEXT,"
    "  media_path TEXT,"
    "  msg_type INTEGER DEFAULT 1,"
    "  original_time INTEGER,"
    "  revoke_time INTEGER DEFAULT (strftime('%%s','now')),"
    "  raw_xml TEXT"
    ");";

static const char *INSERT_SQL =
    "INSERT INTO revoked_messages "
    "(platform, msg_id, chat_id, sender, sender_name, content, media_path, msg_type, original_time, revoke_time) "
    "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);";

// 确保目录存在
static void ensure_dir(const char *path) {
    char tmp[1024];
    snprintf(tmp, sizeof(tmp), "%s", path);
    char *p = strrchr(tmp, '/');
    if (p) {
        *p = '\0';
        mkdir(tmp, 0755);
    }
}

static const char *default_db_path(void) {
    static char path[1024];
    const char *home = getenv("HOME");
    if (!home) home = "/tmp";
    snprintf(path, sizeof(path),
             "%s/Library/Application Support/WechatTools/revoked.db", home);
    return path;
}

int storage_init(const char *path) {
    if (db) return 0; // 已初始化

    if (!path) path = default_db_path();
    ensure_dir(path);

    int rc = sqlite3_open(path, &db);
    if (rc != SQLITE_OK) {
        fprintf(stderr, "[WechatTools] 无法打开数据库: %s\n", sqlite3_errmsg(db));
        db = NULL;
        return -1;
    }

    char *err = NULL;
    rc = sqlite3_exec(db, CREATE_TABLE_SQL, NULL, NULL, &err);
    if (rc != SQLITE_OK) {
        fprintf(stderr, "[WechatTools] 建表失败: %s\n", err);
        sqlite3_free(err);
        return -1;
    }

    return 0;
}

int storage_save(const RevokedMessage *msg, Platform platform) {
    if (!db) {
        if (storage_init(NULL) != 0) return -1;
    }

    sqlite3_stmt *stmt = NULL;
    int rc = sqlite3_prepare_v2(db, INSERT_SQL, -1, &stmt, NULL);
    if (rc != SQLITE_OK) {
        fprintf(stderr, "[WechatTools] SQL prepare 失败: %s\n", sqlite3_errmsg(db));
        return -1;
    }

    sqlite3_bind_text(stmt, 1, platform_name(platform), -1, SQLITE_STATIC);
    sqlite3_bind_int64(stmt, 2, msg->msg_id);
    sqlite3_bind_text(stmt, 3, msg->chat_id ? msg->chat_id : "", -1, SQLITE_STATIC);
    sqlite3_bind_text(stmt, 4, msg->sender ? msg->sender : "", -1, SQLITE_STATIC);
    sqlite3_bind_text(stmt, 5, msg->sender_name ? msg->sender_name : "", -1, SQLITE_STATIC);
    sqlite3_bind_text(stmt, 6, msg->content ? msg->content : "", -1, SQLITE_STATIC);
    sqlite3_bind_text(stmt, 7, msg->media_path ? msg->media_path : "", -1, SQLITE_STATIC);
    sqlite3_bind_int(stmt, 8, msg->msg_type);
    sqlite3_bind_int64(stmt, 9, msg->original_time);
    sqlite3_bind_int64(stmt, 10, msg->revoke_time ? msg->revoke_time : (int64_t)time(NULL));

    rc = sqlite3_step(stmt);
    sqlite3_finalize(stmt);

    if (rc != SQLITE_DONE) {
        fprintf(stderr, "[WechatTools] 保存失败: %s\n", sqlite3_errmsg(db));
        return -1;
    }

    return 0;
}

void storage_close(void) {
    if (db) {
        sqlite3_close(db);
        db = NULL;
    }
}
