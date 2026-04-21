// WechatTools macOS 防撤回 - 核心 Hook
// 通过 method swizzling 拦截微信撤回消息处理

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "notify.h"
#include "../../shared/db/storage.h"
#include "../../shared/model/message.h"

// ============================================================
// 工具函数：从撤回 XML 中提取信息
// ============================================================

// 撤回消息的 XML 格式示例：
// <sysmsg type="revokemsg">
//   <revokemsg>
//     <session>wxid_xxx</session>
//     <msgid>1234567890</msgid>
//     <newmsgid>9876543210</newmsgid>
//     <replacemsg><![CDATA["xxx" 撤回了一条消息]]></replacemsg>
//   </revokemsg>
// </sysmsg>

static int64_t extract_new_msg_id(NSString *xml) {
    NSRange start = [xml rangeOfString:@"<newmsgid>"];
    NSRange end = [xml rangeOfString:@"</newmsgid>"];
    if (start.location == NSNotFound || end.location == NSNotFound) return 0;

    NSUInteger from = start.location + start.length;
    NSString *idStr = [xml substringWithRange:NSMakeRange(from, end.location - from)];
    return [idStr longLongValue];
}

static NSString *extract_session(NSString *xml) {
    NSRange start = [xml rangeOfString:@"<session>"];
    NSRange end = [xml rangeOfString:@"</session>"];
    if (start.location == NSNotFound || end.location == NSNotFound) return nil;

    NSUInteger from = start.location + start.length;
    return [xml substringWithRange:NSMakeRange(from, end.location - from)];
}

static NSString *extract_replace_msg(NSString *xml) {
    NSRange start = [xml rangeOfString:@"<replacemsg><![CDATA["];
    NSRange end = [xml rangeOfString:@"]]></replacemsg>"];
    if (start.location == NSNotFound || end.location == NSNotFound) return nil;

    NSUInteger from = start.location + start.length;
    return [xml substringWithRange:NSMakeRange(from, end.location - from)];
}

// ============================================================
// 消息缓存：保存最近的消息用于撤回时查找原文
// ============================================================

static NSMutableDictionary<NSNumber *, NSDictionary *> *messageCache = nil;
static const NSUInteger kMaxCacheSize = 5000;

static void cache_message(int64_t msgId, NSString *content, NSString *sender,
                          NSString *senderName, NSString *chatId, int msgType) {
    if (!messageCache) {
        messageCache = [NSMutableDictionary dictionaryWithCapacity:kMaxCacheSize];
    }

    // 简单的 LRU：超过上限时清掉一半
    if (messageCache.count >= kMaxCacheSize) {
        NSArray *keys = [messageCache.allKeys sortedArrayUsingSelector:@selector(compare:)];
        NSArray *toRemove = [keys subarrayWithRange:NSMakeRange(0, kMaxCacheSize / 2)];
        [messageCache removeObjectsForKeys:toRemove];
    }

    messageCache[@(msgId)] = @{
        @"content": content ?: @"",
        @"sender": sender ?: @"",
        @"senderName": senderName ?: @"",
        @"chatId": chatId ?: @"",
        @"msgType": @(msgType),
        @"time": @((int64_t)[[NSDate date] timeIntervalSince1970])
    };
}

static NSDictionary *get_cached_message(int64_t msgId) {
    return messageCache[@(msgId)];
}

// ============================================================
// Hook: 拦截消息添加（用于缓存）
// ============================================================

// MessageService / MessageData 的消息添加方法
// 类名和方法名因版本而异，这里用通用的 swizzle 模式

static void swizzle_method(Class cls, SEL original, SEL replacement) {
    Method origMethod = class_getInstanceMethod(cls, original);
    Method replMethod = class_getInstanceMethod(cls, replacement);
    if (!origMethod || !replMethod) return;

    BOOL added = class_addMethod(cls,
                                 original,
                                 method_getImplementation(replMethod),
                                 method_getTypeEncoding(replMethod));
    if (added) {
        class_replaceMethod(cls,
                            replacement,
                            method_getImplementation(origMethod),
                            method_getTypeEncoding(origMethod));
    } else {
        method_exchangeImplementations(origMethod, replMethod);
    }
}

// ============================================================
// Hook: 拦截撤回消息
// ============================================================

// 动态查找并 hook 撤回处理
// 微信 macOS 版中，撤回消息通过 type=10002 的系统消息触发
// 核心类通常是 MessageService 或 FFProcessReqSvrZZ

static void handle_revoke(NSString *msgContent) {
    @autoreleasepool {
        if (![msgContent containsString:@"revokemsg"]) return;

        int64_t originalMsgId = extract_new_msg_id(msgContent);
        NSString *session = extract_session(msgContent);
        NSString *replaceMsg = extract_replace_msg(msgContent);

        NSLog(@"[WechatTools] 检测到撤回 - session: %@, msgId: %lld, hint: %@",
              session, originalMsgId, replaceMsg);

        // 从缓存中查找原消息
        NSDictionary *cached = get_cached_message(originalMsgId);

        RevokedMessage msg = {0};
        msg.msg_id = originalMsgId;
        msg.chat_id = (char *)[session UTF8String];
        msg.revoke_time = (int64_t)[[NSDate date] timeIntervalSince1970];

        if (cached) {
            msg.content = (char *)[cached[@"content"] UTF8String];
            msg.sender = (char *)[cached[@"sender"] UTF8String];
            msg.sender_name = (char *)[cached[@"senderName"] UTF8String];
            msg.msg_type = [cached[@"msgType"] intValue];
            msg.original_time = [cached[@"time"] longLongValue];
        } else {
            // 没有缓存，只能记录撤回提示
            msg.content = (char *)[replaceMsg UTF8String];
            msg.sender_name = "";
            msg.msg_type = 1;
        }

        // 存储到数据库
        storage_save(&msg, PLATFORM_MACOS);

        // 发送系统通知
        const char *name = cached ? [cached[@"senderName"] UTF8String] : "未知";
        const char *text = cached ? [cached[@"content"] UTF8String] :
                           [replaceMsg UTF8String];
        notify_revoked(name, text);
    }
}

// ============================================================
// 运行时 Hook 安装
// ============================================================

// 通用的消息处理 hook：拦截所有收到的消息
// 用于缓存消息内容 + 检测撤回

typedef void (*AddMsgFunc)(id, SEL, id, id);
static AddMsgFunc originalAddMsg = NULL;

static void hookedAddMsg(id self, SEL _cmd, id msgData, id extra) {
    @autoreleasepool {
        // 尝试提取消息信息并缓存
        @try {
            int64_t msgId = 0;
            NSString *content = nil;
            NSString *sender = nil;
            NSString *senderName = nil;
            NSString *chatId = nil;
            int msgType = 1;

            // 通过 KVC 尝试获取字段（兼容不同版本）
            if ([msgData respondsToSelector:@selector(valueForKey:)]) {
                id mid = [msgData valueForKey:@"m_uiMesLocalID"];
                if (!mid) mid = [msgData valueForKey:@"m_n64MesLocalID"];
                if (!mid) mid = [msgData valueForKey:@"messageId"];
                if (mid) msgId = [mid longLongValue];

                content = [msgData valueForKey:@"m_nsContent"];
                if (!content) content = [msgData valueForKey:@"content"];

                sender = [msgData valueForKey:@"m_nsFromUsr"];
                if (!sender) sender = [msgData valueForKey:@"fromUser"];

                chatId = [msgData valueForKey:@"m_nsToUsr"];
                if (!chatId) chatId = [msgData valueForKey:@"toUser"];

                id type = [msgData valueForKey:@"m_uiMessageType"];
                if (!type) type = [msgData valueForKey:@"messageType"];
                if (type) msgType = [type intValue];
            }

            // 缓存消息
            if (msgId > 0) {
                cache_message(msgId, content, sender, senderName, chatId, msgType);
            }

            // 检查是否是撤回消息 (type 10002)
            if (msgType == 10002 && content) {
                handle_revoke(content);
                return; // 不调用原方法，阻止撤回
            }
        } @catch (NSException *e) {
            NSLog(@"[WechatTools] hook 异常: %@", e);
        }
    }

    // 调用原方法
    if (originalAddMsg) {
        originalAddMsg(self, _cmd, msgData, extra);
    }
}

// ============================================================
// dylib 入口
// ============================================================

__attribute__((constructor))
static void wechattools_init(void) {
    @autoreleasepool {
        NSLog(@"[WechatTools] ====== 防撤回插件已加载 ======");

        // 初始化存储
        if (storage_init(NULL) != 0) {
            NSLog(@"[WechatTools] 数据库初始化失败！");
            return;
        }

        // 初始化消息缓存
        messageCache = [NSMutableDictionary dictionaryWithCapacity:1000];

        // 尝试 hook 消息处理方法
        // 微信不同版本类名可能不同，按优先级尝试
        NSArray *targetClasses = @[
            @"MessageService",
            @"CMessageMgr",
            @"FFProcessReqSvrZZ",
            @"MASPreLoginMgr"
        ];

        NSArray *targetSelectors = @[
            @"AddMsg:msgData:",
            @"onAddMsg:msgData:",
            @"addMsg:msgData:",
            @"MessageReturn:",
        ];

        BOOL hooked = NO;
        for (NSString *clsName in targetClasses) {
            Class cls = NSClassFromString(clsName);
            if (!cls) continue;

            for (NSString *selName in targetSelectors) {
                SEL sel = NSSelectorFromString(selName);
                Method m = class_getInstanceMethod(cls, sel);
                if (!m) continue;

                originalAddMsg = (AddMsgFunc)method_getImplementation(m);
                method_setImplementation(m, (IMP)hookedAddMsg);
                NSLog(@"[WechatTools] ✅ Hook 成功: %@.%@", clsName, selName);
                hooked = YES;
                break;
            }
            if (hooked) break;
        }

        if (!hooked) {
            NSLog(@"[WechatTools] ⚠️ 未找到目标方法，尝试运行时扫描...");

            // 备用方案：扫描所有类，找包含 "Msg" 和 "Add" 的方法
            unsigned int classCount = 0;
            Class *classes = objc_copyClassList(&classCount);
            for (unsigned int i = 0; i < classCount; i++) {
                NSString *name = NSStringFromClass(classes[i]);
                if (![name containsString:@"Message"] && ![name containsString:@"Msg"]) continue;

                unsigned int methodCount = 0;
                Method *methods = class_copyMethodList(classes[i], &methodCount);
                for (unsigned int j = 0; j < methodCount; j++) {
                    NSString *selName = NSStringFromSelector(method_getName(methods[j]));
                    if ([selName containsString:@"AddMsg"] || [selName containsString:@"addMsg"] ||
                        [selName containsString:@"onRevoke"] || [selName containsString:@"revoke"]) {
                        NSLog(@"[WechatTools] 📍 发现候选: %@.%@", name, selName);
                    }
                }
                free(methods);
            }
            free(classes);
        }

        NSLog(@"[WechatTools] ====== 初始化完成 ======");
    }
}

__attribute__((destructor))
static void wechattools_cleanup(void) {
    storage_close();
    NSLog(@"[WechatTools] 插件已卸载");
}
