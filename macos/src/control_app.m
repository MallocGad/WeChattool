#import <AppKit/AppKit.h>

@interface ControlAppDelegate : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) NSTextView *outputView;
@property(nonatomic, copy) NSString *projectDir;
@property(nonatomic, copy) NSString *scriptPath;
@end

@implementation ControlAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;

    NSString *resourceScript = [[NSBundle mainBundle] pathForResource:@"wechattools" ofType:@"sh"];
    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
    NSString *buildDir = [bundlePath stringByDeletingLastPathComponent];
    self.projectDir = [buildDir stringByDeletingLastPathComponent];
    self.scriptPath = resourceScript ?: [self.projectDir stringByAppendingPathComponent:@"scripts/wechattools.sh"];

    [self buildWindow];
    [self runStatus:nil];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (void)buildWindow {
    NSRect frame = NSMakeRect(0, 0, 560, 360);
    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:(NSWindowStyleMaskTitled |
                                                         NSWindowStyleMaskClosable |
                                                         NSWindowStyleMaskMiniaturizable)
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"WechatTools";
    [self.window center];

    NSView *contentView = self.window.contentView;

    NSTextField *title = [self labelWithText:@"微信防撤回控制台" fontSize:22 bold:YES];
    title.frame = NSMakeRect(24, 304, 512, 32);
    [contentView addSubview:title];

    NSTextField *subtitle = [self labelWithText:@"启用或关闭 macOS 微信防撤回插件" fontSize:13 bold:NO];
    subtitle.frame = NSMakeRect(24, 280, 512, 20);
    subtitle.textColor = NSColor.secondaryLabelColor;
    [contentView addSubview:subtitle];

    NSArray<NSButton *> *buttons = @[
        [self buttonWithTitle:@"启用" action:@selector(runStart:)],
        [self buttonWithTitle:@"关闭" action:@selector(runStop:)],
        [self buttonWithTitle:@"重启" action:@selector(runRestart:)],
        [self buttonWithTitle:@"状态" action:@selector(runStatus:)],
        [self buttonWithTitle:@"查看记录" action:@selector(runView:)]
    ];

    CGFloat x = 24;
    for (NSButton *button in buttons) {
        button.frame = NSMakeRect(x, 236, 92, 34);
        [contentView addSubview:button];
        x += 102;
    }

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(24, 24, 512, 194)];
    scrollView.borderType = NSBezelBorder;
    scrollView.hasVerticalScroller = YES;
    scrollView.hasHorizontalScroller = NO;

    self.outputView = [[NSTextView alloc] initWithFrame:scrollView.bounds];
    self.outputView.editable = NO;
    self.outputView.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    self.outputView.textColor = NSColor.labelColor;
    self.outputView.backgroundColor = NSColor.textBackgroundColor;
    self.outputView.string = @"";
    scrollView.documentView = self.outputView;
    [contentView addSubview:scrollView];

    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (NSTextField *)labelWithText:(NSString *)text fontSize:(CGFloat)fontSize bold:(BOOL)bold {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = bold ? [NSFont boldSystemFontOfSize:fontSize] : [NSFont systemFontOfSize:fontSize];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    return label;
}

- (NSButton *)buttonWithTitle:(NSString *)title action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    button.bezelStyle = NSBezelStyleRounded;
    return button;
}

- (NSString *)shellQuote:(NSString *)value {
    NSString *escaped = [value stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
    return [NSString stringWithFormat:@"'%@'", escaped];
}

- (NSString *)appleScriptQuote:(NSString *)value {
    NSString *escaped = [value stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    return [NSString stringWithFormat:@"\"%@\"", escaped];
}

- (void)setOutput:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.outputView.string = text ?: @"";
        [self.outputView scrollRangeToVisible:NSMakeRange(self.outputView.string.length, 0)];
    });
}

- (NSString *)runTaskWithArguments:(NSArray<NSString *> *)arguments {
    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/bin/bash";
    task.arguments = arguments;

    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;

    @try {
        [task launch];
        [task waitUntilExit];
    } @catch (NSException *exception) {
        return [NSString stringWithFormat:@"执行失败: %@\n", exception.reason];
    }

    NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
    NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    return [output stringByAppendingFormat:@"\n退出码: %d\n", task.terminationStatus];
}

- (void)runNormalCommand:(NSString *)command {
    [self setOutput:[NSString stringWithFormat:@"正在执行 %@...\n", command]];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *output = [self runTaskWithArguments:@[self.scriptPath, command]];
        [self setOutput:output];
    });
}

- (void)runPrivilegedCommand:(NSString *)command {
    [self setOutput:[NSString stringWithFormat:@"正在请求管理员权限执行 %@...\n", command]];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *shellCommand = [NSString stringWithFormat:@"/bin/bash %@ %@",
                                  [self shellQuote:self.scriptPath],
                                  [self shellQuote:command]];
        NSString *script = [NSString stringWithFormat:@"do shell script %@ with administrator privileges",
                            [self appleScriptQuote:shellCommand]];

        NSTask *task = [[NSTask alloc] init];
        task.launchPath = @"/usr/bin/osascript";
        task.arguments = @[@"-e", script];

        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        task.standardError = pipe;

        @try {
            [task launch];
            [task waitUntilExit];
        } @catch (NSException *exception) {
            [self setOutput:[NSString stringWithFormat:@"执行失败: %@\n", exception.reason]];
            return;
        }

        NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
        NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        [self setOutput:[output stringByAppendingFormat:@"\n退出码: %d\n", task.terminationStatus]];
    });
}

- (void)runStart:(id)sender {
    (void)sender;
    [self runPrivilegedCommand:@"start"];
}

- (void)runStop:(id)sender {
    (void)sender;
    [self runPrivilegedCommand:@"stop"];
}

- (void)runRestart:(id)sender {
    (void)sender;
    [self runPrivilegedCommand:@"restart"];
}

- (void)runStatus:(id)sender {
    (void)sender;
    [self runNormalCommand:@"status"];
}

- (void)runView:(id)sender {
    (void)sender;
    [self runNormalCommand:@"view"];
}

@end

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;

    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        ControlAppDelegate *delegate = [[ControlAppDelegate alloc] init];
        app.delegate = delegate;
        [app run];
    }

    return 0;
}
