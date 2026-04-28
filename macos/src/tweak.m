// WechatTools macOS 防撤回 - 核心 Hook
// 通过 method swizzling 拦截微信撤回消息处理

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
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

static id safe_value_for_keys(id obj, NSArray<NSString *> *keys) {
    if (!obj) return nil;

    for (NSString *key in keys) {
        @try {
            id value = nil;
            SEL getter = NSSelectorFromString(key);
            if ([obj respondsToSelector:getter]) {
                value = ((id (*)(id, SEL))objc_msgSend)(obj, getter);
            } else if ([obj respondsToSelector:@selector(valueForKey:)]) {
                value = [obj valueForKey:key];
            }
            if (value && value != (id)[NSNull null]) return value;
        } @catch (__unused NSException *e) {
            continue;
        }
    }

    return nil;
}

static NSString *string_from_object(id obj) {
    if (!obj || obj == (id)[NSNull null]) return nil;
    if ([obj isKindOfClass:[NSString class]]) return obj;
    if ([obj isKindOfClass:[NSData class]]) {
        return [[NSString alloc] initWithData:obj encoding:NSUTF8StringEncoding];
    }

    id stringValue = safe_value_for_keys(obj, @[@"string", @"msgContent", @"content"]);
    if ([stringValue isKindOfClass:[NSString class]]) return stringValue;

    if ([obj respondsToSelector:@selector(description)]) {
        return [obj description];
    }

    return nil;
}

static NSString *revoke_xml_from_object(id obj) {
    NSString *text = string_from_object(obj);
    if ([text containsString:@"revokemsg"]) return text;

    id content = safe_value_for_keys(obj, @[@"msgContent", @"content", @"m_nsContent"]);
    text = string_from_object(content);
    if ([text containsString:@"revokemsg"]) return text;

    return nil;
}

static int int_from_object(id obj, int fallback) {
    if (!obj || obj == (id)[NSNull null]) return fallback;
    if ([obj respondsToSelector:@selector(intValue)]) return [obj intValue];
    if ([obj respondsToSelector:@selector(integerValue)]) return (int)[obj integerValue];
    return fallback;
}

static int64_t int64_from_object(id obj, int64_t fallback) {
    if (!obj || obj == (id)[NSNull null]) return fallback;
    if ([obj respondsToSelector:@selector(longLongValue)]) return [obj longLongValue];
    if ([obj respondsToSelector:@selector(integerValue)]) return [obj integerValue];
    return fallback;
}

// ============================================================
// 微信内部消息访问 + 消息缓存兜底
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

static id wechat_service(NSString *className) {
    Class centerClass = NSClassFromString(@"MMServiceCenter");
    Class serviceClass = NSClassFromString(className);
    if (!centerClass || !serviceClass) return nil;

    SEL defaultCenterSel = NSSelectorFromString(@"defaultCenter");
    SEL getServiceSel = NSSelectorFromString(@"getService:");
    if (![centerClass respondsToSelector:defaultCenterSel]) return nil;

    id center = ((id (*)(id, SEL))objc_msgSend)(centerClass, defaultCenterSel);
    if (!center || ![center respondsToSelector:getServiceSel]) return nil;

    return ((id (*)(id, SEL, Class))objc_msgSend)(center, getServiceSel, serviceClass);
}

static id query_original_message(NSString *session, int64_t svrId) {
    if (!session.length || svrId <= 0) return nil;

    NSArray *services = @[@"FFProcessReqsvrZZ", @"MessageService"];
    SEL getMsgDataSel = NSSelectorFromString(@"GetMsgData:svrId:");

    for (NSString *serviceName in services) {
        id service = wechat_service(serviceName);
        if (!service || ![service respondsToSelector:getMsgDataSel]) continue;

        @try {
            id msg = ((id (*)(id, SEL, id, long long))objc_msgSend)(service, getMsgDataSel, session, (long long)svrId);
            if (msg) {
                NSLog(@"[WechatTools] 通过 %@ 反查到原消息: %@", serviceName, msg);
                return msg;
            }
        } @catch (NSException *e) {
            NSLog(@"[WechatTools] %@ GetMsgData 失败: %@", serviceName, e);
        }
    }

    return nil;
}

static NSString *message_real_content(id msgData) {
    id content = nil;
    @try {
        SEL realContentSel = NSSelectorFromString(@"getRealMessageContent");
        if ([msgData respondsToSelector:realContentSel]) {
            content = ((id (*)(id, SEL))objc_msgSend)(msgData, realContentSel);
        }
    } @catch (__unused NSException *e) {
        content = nil;
    }

    if (!content) {
        content = safe_value_for_keys(msgData, @[@"msgContent", @"content", @"m_nsContent"]);
    }

    return string_from_object(content);
}

static int message_type(id msgData) {
    id type = safe_value_for_keys(msgData, @[@"messageType", @"msgType", @"m_uiMessageType"]);
    return int_from_object(type, 1);
}

static int64_t message_create_time(id msgData) {
    id ts = safe_value_for_keys(msgData, @[@"msgCreateTime", @"createTime", @"m_uiCreateTime"]);
    return int64_from_object(ts, (int64_t)[[NSDate date] timeIntervalSince1970]);
}

static NSString *message_sender(id msgData) {
    return string_from_object(safe_value_for_keys(msgData, @[
        @"fromUsrName", @"fromUserName", @"m_nsFromUsr", @"m_nsRealChatUsr", @"sender"
    ]));
}

static NSString *message_sender_name(id msgData) {
    return string_from_object(safe_value_for_keys(msgData, @[
        @"groupChatSenderDisplayName", @"senderDisplayName", @"displayName", @"nickName", @"senderName"
    ]));
}

static NSString *message_chat_id(id msgData, NSString *fallbackSession) {
    NSString *chatId = string_from_object(safe_value_for_keys(msgData, @[
        @"toUsrName", @"toUserName", @"m_nsToUsr", @"chatName"
    ]));
    return chatId.length ? chatId : fallbackSession;
}

static NSString *type_placeholder(id msgData, int msgType) {
    @try {
        if ([msgData respondsToSelector:NSSelectorFromString(@"isCustomEmojiMsg")] &&
            ((BOOL (*)(id, SEL))objc_msgSend)(msgData, NSSelectorFromString(@"isCustomEmojiMsg"))) return @"[表情]";
        if ([msgData respondsToSelector:NSSelectorFromString(@"isImgMsg")] &&
            ((BOOL (*)(id, SEL))objc_msgSend)(msgData, NSSelectorFromString(@"isImgMsg"))) return @"[图片]";
        if ([msgData respondsToSelector:NSSelectorFromString(@"isVideoMsg")] &&
            ((BOOL (*)(id, SEL))objc_msgSend)(msgData, NSSelectorFromString(@"isVideoMsg"))) return @"[视频]";
        if ([msgData respondsToSelector:NSSelectorFromString(@"isVoiceMsg")] &&
            ((BOOL (*)(id, SEL))objc_msgSend)(msgData, NSSelectorFromString(@"isVoiceMsg"))) return @"[语音]";
    } @catch (__unused NSException *e) {
    }

    switch (msgType) {
        case 3: return @"[图片]";
        case 34: return @"[语音]";
        case 43: return @"[视频]";
        case 47: return @"[表情]";
        case 49: return @"[文件/链接]";
        default: return @"[非文本消息]";
    }
}

static NSString *display_sender(NSString *senderName, NSString *sender) {
    if (senderName.length) return senderName;
    if (sender.length) return sender;
    return @"未知";
}

static NSString *notice_content(NSString *senderName, NSString *sender, NSString *content, NSString *placeholder) {
    NSString *name = display_sender(senderName, sender);
    NSString *body = content.length ? content : (placeholder.length ? placeholder : @"[无法获取]");
    return [NSString stringWithFormat:@"[防撤回] %@ 撤回了一条消息: %@", name, body];
}

static void add_local_notice(NSString *session, id originalMsg, NSString *noticeText) {
    if (!session.length || !noticeText.length) return;

    id service = wechat_service(@"MessageService");
    if (!service) service = wechat_service(@"FFProcessReqsvrZZ");
    if (!service || ![service respondsToSelector:NSSelectorFromString(@"AddLocalMsg:msgData:")]) return;

    Class messageDataClass = NSClassFromString(@"MessageData");
    if (!messageDataClass) return;

    @try {
        id localMsg = nil;
        SEL initWithMsgTypeSel = NSSelectorFromString(@"initWithMsgType:");
        if ([messageDataClass instancesRespondToSelector:initWithMsgTypeSel]) {
            localMsg = ((id (*)(id, SEL, int))objc_msgSend)([messageDataClass alloc], initWithMsgTypeSel, 10000);
        } else {
            localMsg = [[messageDataClass alloc] init];
        }
        if (!localMsg) return;

        NSString *from = string_from_object(safe_value_for_keys(originalMsg, @[@"toUsrName", @"toUserName", @"m_nsToUsr"])) ?: session;
        NSString *to = string_from_object(safe_value_for_keys(originalMsg, @[@"fromUsrName", @"fromUserName", @"m_nsFromUsr"])) ?: session;

        SEL setFromSel = NSSelectorFromString(@"setFromUsrName:");
        SEL setToSel = NSSelectorFromString(@"setToUsrName:");
        SEL setStatusSel = NSSelectorFromString(@"setMsgStatus:");
        SEL setContentSel = NSSelectorFromString(@"setMsgContent:");
        SEL setTimeSel = NSSelectorFromString(@"setMsgCreateTime:");

        if ([localMsg respondsToSelector:setFromSel]) ((void (*)(id, SEL, id))objc_msgSend)(localMsg, setFromSel, from);
        if ([localMsg respondsToSelector:setToSel]) ((void (*)(id, SEL, id))objc_msgSend)(localMsg, setToSel, to);
        if ([localMsg respondsToSelector:setStatusSel]) ((void (*)(id, SEL, int))objc_msgSend)(localMsg, setStatusSel, 4);
        if ([localMsg respondsToSelector:setContentSel]) ((void (*)(id, SEL, id))objc_msgSend)(localMsg, setContentSel, noticeText);
        if ([localMsg respondsToSelector:setTimeSel]) {
            int ts = originalMsg ? (int)message_create_time(originalMsg) : (int)[[NSDate date] timeIntervalSince1970];
            ((void (*)(id, SEL, int))objc_msgSend)(localMsg, setTimeSel, ts);
        }

        ((void (*)(id, SEL, id, id))objc_msgSend)(service, NSSelectorFromString(@"AddLocalMsg:msgData:"), session, localMsg);
        NSLog(@"[WechatTools] 已插入本地防撤回提示");
    } @catch (NSException *e) {
        NSLog(@"[WechatTools] 插入本地提示失败: %@", e);
    }
}

// ============================================================
// Hook: 拦截撤回消息
// ============================================================

// 动态查找并 hook 撤回处理
// 微信 macOS 版中，撤回消息通过 type=10002 的系统消息触发
// 核心类通常是 MessageService 或 FFProcessReqSvrZZ

static BOOL handle_revoke(NSString *msgContent) {
    @autoreleasepool {
        if (![msgContent containsString:@"revokemsg"]) return NO;

        int64_t originalMsgId = extract_new_msg_id(msgContent);
        NSString *session = extract_session(msgContent);
        NSString *replaceMsg = extract_replace_msg(msgContent);

        NSLog(@"[WechatTools] 检测到撤回 - session: %@, msgId: %lld, hint: %@",
              session, originalMsgId, replaceMsg);

        // 优先通过微信内部服务按 session + newmsgid 反查原消息，缓存只作兜底。
        id originalMsg = query_original_message(session, originalMsgId);
        NSDictionary *cached = get_cached_message(originalMsgId);

        RevokedMessage msg = {0};
        msg.msg_id = originalMsgId;
        msg.chat_id = (char *)[session UTF8String];
        msg.revoke_time = (int64_t)[[NSDate date] timeIntervalSince1970];

        NSString *sender = nil;
        NSString *senderName = nil;
        NSString *content = nil;
        NSString *chatId = session;
        int msgType = 1;
        int64_t originalTime = 0;

        if (originalMsg) {
            sender = message_sender(originalMsg);
            senderName = message_sender_name(originalMsg);
            content = message_real_content(originalMsg);
            msgType = message_type(originalMsg);
            originalTime = message_create_time(originalMsg);
            chatId = message_chat_id(originalMsg, session);
        } else if (cached) {
            content = cached[@"content"];
            sender = cached[@"sender"];
            senderName = cached[@"senderName"];
            chatId = cached[@"chatId"] ?: session;
            msgType = [cached[@"msgType"] intValue];
            originalTime = [cached[@"time"] longLongValue];
        }

        if (originalMsg || cached) {
            NSString *placeholder = originalMsg ? type_placeholder(originalMsg, msgType) : nil;
            if (!content.length) content = placeholder;
            msg.chat_id = (char *)[chatId UTF8String];
            msg.content = (char *)[content UTF8String];
            msg.sender = (char *)[sender UTF8String];
            msg.sender_name = (char *)[senderName UTF8String];
            msg.msg_type = msgType;
            msg.original_time = originalTime;
        } else {
            // 没有缓存，只能记录撤回提示
            msg.content = (char *)[replaceMsg UTF8String];
            msg.sender_name = "";
            msg.msg_type = 1;
        }

        // 存储到数据库
        storage_save(&msg, PLATFORM_MACOS);

        NSString *notice = notice_content(senderName, sender, content, originalMsg ? type_placeholder(originalMsg, msgType) : replaceMsg);
        add_local_notice(session, originalMsg, notice);

        // 发送系统通知
        notify_revoked([display_sender(senderName, sender) UTF8String], [notice UTF8String]);
        return YES;
    }
}

// ============================================================
// 运行时 Hook 安装
// ============================================================

// 通用的消息处理 hook：拦截所有收到的消息
// 用于缓存消息内容 + 检测撤回

typedef void (*AddMsgFunc)(id, SEL, id, id);
static AddMsgFunc originalAddMsg = NULL;
typedef void (*OneArgFunc)(id, SEL, id);
typedef void (*TwoArgFunc)(id, SEL, id, id);
static OneArgFunc originalRevokeOneArg = NULL;
static TwoArgFunc originalRevokeTwoArg = NULL;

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
            id mid = safe_value_for_keys(msgData, @[
                @"m_n64MesSvrID", @"m_n64MesSvrId", @"msgSvrId", @"svrId",
                @"m_uiMesLocalID", @"m_n64MesLocalID", @"messageId"
            ]);
            msgId = int64_from_object(mid, 0);

            content = message_real_content(msgData);
            sender = message_sender(msgData);
            senderName = message_sender_name(msgData);
            chatId = message_chat_id(msgData, nil);
            msgType = message_type(msgData);

            // 缓存消息
            if (msgId > 0) {
                cache_message(msgId, content, sender, senderName, chatId, msgType);
            }

            // 检查是否是撤回消息 (type 10002)
            if (msgType == 10002 && [content containsString:@"revokemsg"]) {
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

static void hookedRevokeOneArg(id self, SEL _cmd, id arg) {
    NSString *xml = revoke_xml_from_object(arg);
    if (xml && handle_revoke(xml)) return;
    if (originalRevokeOneArg) originalRevokeOneArg(self, _cmd, arg);
}

static void hookedRevokeTwoArg(id self, SEL _cmd, id arg1, id arg2) {
    NSString *xml = revoke_xml_from_object(arg1) ?: revoke_xml_from_object(arg2);
    if (xml && handle_revoke(xml)) return;
    if (originalRevokeTwoArg) originalRevokeTwoArg(self, _cmd, arg1, arg2);
}

static BOOL install_hook(Class cls, NSString *selName, IMP newImp, IMP *originalOut) {
    SEL sel = NSSelectorFromString(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    if (originalOut) *originalOut = method_getImplementation(m);
    method_setImplementation(m, newImp);
    NSLog(@"[WechatTools] Hook 成功: %@.%@", NSStringFromClass(cls), selName);
    return YES;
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

        BOOL hooked = NO;

        // 优先 hook 撤回专用入口；这些入口可以拿到 revokemsg XML，再用 newmsgid 反查原消息。
        NSArray *revokeTargets = @[
            @[@"FFProcessReqsvrZZ", @"FFToNameFavChatZZ:sessionMsgList:", @"2"],
            @[@"MessageService", @"FFToNameFavChatZZ:sessionMsgList:", @"2"],
            @[@"MessageService", @"FFToNameFavChatZZ:", @"1"],
            @[@"MessageService", @"onRevokeMsg:", @"1"],
        ];

        for (NSArray *target in revokeTargets) {
            NSString *clsName = target[0];
            NSString *selName = target[1];
            BOOL twoArgs = [target[2] isEqualToString:@"2"];
            Class cls = NSClassFromString(clsName);
            if (!cls) continue;

            if (twoArgs) {
                if (install_hook(cls, selName, (IMP)hookedRevokeTwoArg, (IMP *)&originalRevokeTwoArg)) hooked = YES;
            } else {
                if (install_hook(cls, selName, (IMP)hookedRevokeOneArg, (IMP *)&originalRevokeOneArg)) hooked = YES;
            }
            if (hooked) break;
        }

        // 再 hook 通用 AddMsg 入口，用于缓存兜底，以及处理没有专用撤回入口的版本。
        NSArray *addMsgTargets = @[
            @[@"MessageService", @"AddMsg:msgData:"],
            @[@"CMessageMgr", @"AddMsg:msgData:"],
            @[@"MessageService", @"onAddMsg:msgData:"],
            @[@"MessageService", @"addMsg:msgData:"],
        ];

        for (NSArray *target in addMsgTargets) {
            Class cls = NSClassFromString(target[0]);
            if (!cls) continue;
            if (install_hook(cls, target[1], (IMP)hookedAddMsg, (IMP *)&originalAddMsg)) {
                hooked = YES;
                break;
            }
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
