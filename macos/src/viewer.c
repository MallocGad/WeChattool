// WechatTools CLI 查看器
// 查询本地数据库中保存的撤回消息

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sqlite3.h>

static const char *default_db_path(void) {
    static char path[1024];
    const char *home = getenv("HOME");
    if (!home) home = "/tmp";
    snprintf(path, sizeof(path),
             "%s/Library/Application Support/WechatTools/revoked.db", home);
    return path;
}

static void print_usage(const char *prog) {
    printf("用法: %s [选项]\n", prog);
    printf("  -d <path>    指定数据库路径\n");
    printf("  -n <count>   显示最近 N 条（默认 20）\n");
    printf("  -s <keyword> 搜索关键词\n");
    printf("  -c <chat_id> 按会话筛选\n");
    printf("  -a           显示全部\n");
    printf("  -h           帮助\n");
}

int main(int argc, char *argv[]) {
    const char *db_path = default_db_path();
    int limit = 20;
    const char *keyword = NULL;
    const char *chat_filter = NULL;
    int show_all = 0;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-d") == 0 && i + 1 < argc) {
            db_path = argv[++i];
        } else if (strcmp(argv[i], "-n") == 0 && i + 1 < argc) {
            limit = atoi(argv[++i]);
        } else if (strcmp(argv[i], "-s") == 0 && i + 1 < argc) {
            keyword = argv[++i];
        } else if (strcmp(argv[i], "-c") == 0 && i + 1 < argc) {
            chat_filter = argv[++i];
        } else if (strcmp(argv[i], "-a") == 0) {
            show_all = 1;
        } else {
            print_usage(argv[0]);
            return 0;
        }
    }

    sqlite3 *db = NULL;
    int rc = sqlite3_open_v2(db_path, &db, SQLITE_OPEN_READONLY, NULL);
    if (rc != SQLITE_OK) {
        fprintf(stderr, "无法打开数据库: %s\n", db_path);
        return 1;
    }

    // 构建查询
    char sql[1024];
    int offset = 0;
    offset += snprintf(sql + offset, sizeof(sql) - offset,
                       "SELECT sender_name, content, msg_type, chat_id, "
                       "original_time, revoke_time FROM revoked_messages WHERE 1=1");

    if (keyword) {
        offset += snprintf(sql + offset, sizeof(sql) - offset,
                           " AND content LIKE '%%%s%%'", keyword);
    }
    if (chat_filter) {
        offset += snprintf(sql + offset, sizeof(sql) - offset,
                           " AND chat_id = '%s'", chat_filter);
    }

    offset += snprintf(sql + offset, sizeof(sql) - offset,
                       " ORDER BY revoke_time DESC");

    if (!show_all) {
        snprintf(sql + offset, sizeof(sql) - offset, " LIMIT %d", limit);
    }

    sqlite3_stmt *stmt = NULL;
    rc = sqlite3_prepare_v2(db, sql, -1, &stmt, NULL);
    if (rc != SQLITE_OK) {
        fprintf(stderr, "查询失败: %s\n", sqlite3_errmsg(db));
        sqlite3_close(db);
        return 1;
    }

    // 输出
    printf("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n");
    printf(" 微信防撤回记录\n");
    printf("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n");

    int count = 0;
    while (sqlite3_step(stmt) == SQLITE_ROW) {
        const char *name = (const char *)sqlite3_column_text(stmt, 0);
        const char *content = (const char *)sqlite3_column_text(stmt, 1);
        int msg_type = sqlite3_column_int(stmt, 2);
        const char *chat_id = (const char *)sqlite3_column_text(stmt, 3);
        int64_t revoke_ts = sqlite3_column_int64(stmt, 5);

        // 格式化时间
        time_t t = (time_t)revoke_ts;
        struct tm *tm = localtime(&t);
        char time_buf[64];
        strftime(time_buf, sizeof(time_buf), "%m-%d %H:%M:%S", tm);

        // 消息类型
        const char *type_str;
        switch (msg_type) {
            case 1:  type_str = "文本"; break;
            case 3:  type_str = "图片"; break;
            case 34: type_str = "语音"; break;
            case 43: type_str = "视频"; break;
            case 49: type_str = "文件"; break;
            default: type_str = "其他"; break;
        }

        printf("\n [%s] %s (%s)\n", time_buf, name ? name : "未知", type_str);
        printf(" 会话: %s\n", chat_id ? chat_id : "-");
        printf(" 内容: %s\n", content ? content : "[无法获取]");
        printf("──────────────────────────────────────────────────\n");
        count++;
    }

    if (count == 0) {
        printf("\n 暂无撤回记录 📭\n\n");
    } else {
        printf("\n 共 %d 条记录\n\n", count);
    }

    sqlite3_finalize(stmt);
    sqlite3_close(db);
    return 0;
}
