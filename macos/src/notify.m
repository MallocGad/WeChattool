#import <Foundation/Foundation.h>
#import <objc/runtime.h>

void notify_revoked(const char *sender_name, const char *content) {
    @autoreleasepool {
        NSString *title = [NSString stringWithFormat:@"[防撤回] %s", sender_name ? sender_name : "未知"];
        NSString *body = content ? [NSString stringWithUTF8String:content] : @"[非文本消息]";

        // 使用 NSUserNotificationCenter（macOS 10.x ~ 12 兼容）
        Class UNCClass = NSClassFromString(@"NSUserNotificationCenter");
        Class UNClass = NSClassFromString(@"NSUserNotification");

        if (UNCClass && UNClass) {
            id notification = [[UNClass alloc] init];
            [notification setValue:title forKey:@"title"];
            [notification setValue:body forKey:@"informativeText"];
            [notification setValue:@"com.tencent.xinWeChat" forKey:@"_identityImagePath"];

            id center = [UNCClass performSelector:@selector(defaultUserNotificationCenter)];
            [center performSelector:@selector(deliverNotification:) withObject:notification];
        } else {
            NSLog(@"[WechatTools] 撤回通知: %@ - %@", title, body);
        }
    }
}
