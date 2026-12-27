// This object is linked only into a throwaway bundle with a separate preferences domain.
#import <AppKit/AppKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>

// Only the test bundle's own settings window can enter the optional preview.
static void snapshot(NSWindow *window, void (^resume)(void)) {
    NSString *path = NSProcessInfo.processInfo.environment[@"MYSHOT_TEST_PREVIEW"];
    if (!path.length) { resume(); return; }
    if (@available(macOS 14.4, *)) {
        NSInteger number = window.windowNumber;
        CGFloat scale = window.backingScaleFactor;
        [SCShareableContent getCurrentProcessShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *error) {
            for (SCWindow *w in content.windows) {
                if (w.windowID != number || w.owningApplication.processID != NSProcessInfo.processInfo.processIdentifier) continue;
                SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:w];
                SCStreamConfiguration *config = [SCStreamConfiguration new];
                config.width = lround(w.frame.size.width * scale);
                config.height = lround(w.frame.size.height * scale);
                config.showsCursor = NO;
                config.ignoreShadowsSingleWindow = YES;
                [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef image, NSError *failure) {
                    if (!image) { NSLog(@"窗口预览失败 %@", failure); exit(4); }
                    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
                    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                    if (![png writeToFile:path options:NSDataWritingWithoutOverwriting error:NULL]) exit(5);
                    fprintf(stderr, "PASS 仅采集隔离设置窗口 %zu × %zu\n", CGImageGetWidth(image), CGImageGetHeight(image));
                    dispatch_async(dispatch_get_main_queue(), resume);
                }];
                return;
            }
            NSLog(@"未找到自身设置窗口 %@",error); exit(6);
        }];
    } else { resume(); }
}
static void require(BOOL ok, NSString *check) {
    fprintf(stderr, "%s %s\n", ok ? "PASS" : "FAIL", check.UTF8String);
    if (!ok) { fflush(stderr); _Exit(3); }
}
static void later(void (^step)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 850 * NSEC_PER_MSEC), dispatch_get_main_queue(), step);
}
static NSMenuItem *command(NSString *title) {
    for (NSMenuItem *menu in NSApp.mainMenu.itemArray) {
        NSMenuItem *item = [menu.submenu itemWithTitle:title];
        if (item) return item;
    }
    return nil;
}
static void choose(NSString *title) {
    NSMenuItem *item = command(title);
    require(item != nil && item.enabled, title);
    [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]];
}
@interface ShotHostCheck : NSObject
@end
@implementation ShotHostCheck
+ (void)load {
    @autoreleasepool {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(check:) name:NSApplicationDidFinishLaunchingNotification object:nil];
    }
}
+ (void)check:(NSNotification *)event {
    later(^{
        require([NSBundle.mainBundle.bundleIdentifier hasPrefix:@"io.github.laughmaker.myshot.test."], @"测试偏好已隔离");
        NSLog(@"主菜单 %@", [NSApp.mainMenu.itemArray valueForKey:@"title"]);
        for (NSWindow *w in NSApp.windows) NSLog(@"窗口 %@ %@ level=%ld", w.title, NSStringFromRect(w.frame), (long)w.level);
        NSWindow *settings = nil;
        for (NSWindow *w in NSApp.windows) if ([w.title containsString:@"设置"]) settings = w;
        require(settings && settings.isVisible && settings.level == NSNormalWindowLevel && ![settings isKindOfClass:NSPanel.class], @"正常层级的设置主窗口");
        NSButton *red = [settings standardWindowButton:NSWindowCloseButton];
        require(red && !red.isHiddenOrHasHiddenAncestor && [settings standardWindowButton:NSWindowMiniaturizeButton].enabled && [settings standardWindowButton:NSWindowZoomButton].enabled, @"系统关闭、最小化和缩放");
        NSLog(@"关闭按钮 %@", NSStringFromRect([red convertRect:red.bounds toView:nil]));
        require(NSApp.activationPolicy == NSApplicationActivationPolicyRegular && NSApp.applicationIconImage != nil, @"默认正常应用与 Dock 图标");
        require([command(@"退出 MyShot").keyEquivalent isEqual:@"q"] && [command(@"设置…").keyEquivalent isEqual:@","] && command(@"选择区域截图") && command(@"打开图片并标注…"), @"主菜单、设置与退出快捷键");
        NSRect redFrame = [red convertRect:red.bounds toView:nil];
        require(NSWidth(redFrame) >= 12 && NSMinX(redFrame) >= 16 && NSMaxX(redFrame) < 44 && NSHeight(settings.frame) - NSMidY(redFrame) <= 30, @"左上角系统控件对齐侧栏");
        snapshot(settings, ^{
            [NSApp activateIgnoringOtherApps:YES];
            [settings makeKeyAndOrderFront:nil];
            later(^{ [self exerciseCapture:settings]; });
        });
    });
}
+ (void)exerciseCapture:(NSWindow *)settings {
    // The disposable worker acknowledges the real menu -> JS -> child process path. It never
    // executes the requested operation against the user's desktop, clipboard or microphones.
    NSDictionary *commands = @{
        @"选择区域截图": @"area", @"快速截图": @"quick", @"预设区域尺寸截图": @"preset",
        @"截图上次区域": @"last", @"截图光标下的窗口": @"under", @"延时全屏截图": @"delay",
        @"带壳截图": @"shell", @"全屏截图": @"full", @"取色": @"color",
        @"OCR 文字识别": @"ocr", @"截图翻译": @"translate", @"开始 / 停止录屏": @"record",
        @"录制 GIF": @"gif", @"从剪贴板贴图": @"paste", @"打开贴图库": @"library",
        @"隐藏/显示全部贴图": @"hide", @"打开录音窗口 / 停止录音": @"audio",
        @"截图历史…": @"history", @"打开图片并标注…": @"edit", @"打开项目…": @"project",
        @"试用标注": @"example", @"打开录制恢复文件夹": @"drafts"
    };
    NSString *channel = [NSString stringWithFormat:@"io.github.laughmaker.myshot.test.command.%d", NSProcessInfo.processInfo.processIdentifier];
    NSMutableArray *arrived = [NSMutableArray array];
    __block BOOL exercisedOverlay = NO;
    NSDistributedNotificationCenter *center = NSDistributedNotificationCenter.defaultCenter;
    id token = [center addObserverForName:channel object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        if ([note.object isEqual:@"area"]) exercisedOverlay = [note.userInfo[@"presented"] boolValue];
        if ([note.object isKindOfClass:NSString.class]) [arrived addObject:note.object];
    }];
    const NSInteger number = settings.windowNumber;
    const NSRect frame = settings.frame;
    __block BOOL steady = YES;
    __block NSInteger samples = 0, workerFront = 0, unavailable = 0, otherFront = 0;
    const pid_t host = NSProcessInfo.processInfo.processIdentifier;
    NSString *worker = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"nsh/assets/worker/ShotEngine"];
    require(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == host, @"隔离宿主已在前台");
    NSTimer *sample = [NSTimer scheduledTimerWithTimeInterval:0.008 repeats:YES block:^(NSTimer *timer) {
        ++samples;
        NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
        // Distinguish a worker activation from an interrupted run without logging unrelated apps.
        if (!front) ++unavailable;
        else if (front.processIdentifier != host) {
            if ([front.executableURL.path isEqualToString:worker]) ++workerFront;
            else ++otherFront;
        }
        steady &= settings.isVisible && !settings.isMiniaturized && settings.windowNumber == number
            && NSEqualRects(frame, settings.frame) && settings.alphaValue == 1;
    }];
    for (NSString *label in commands) choose(label);
    later(^{
        [sample invalidate];
        require(exercisedOverlay && samples > 15, @"从区域截图菜单打开实际浮层，获得键盘焦点并按 Esc 退出");
        fprintf(stderr, "前台采样 %ld 次，辅助进程 %ld 次，其他应用 %ld 次，未取得应用 %ld 次\n",
                (long)samples, (long)workerFront, (long)otherFront, (long)unavailable);
        require(steady && settings.isVisible, [NSString stringWithFormat:@"截图期间设置窗口可见且编号、位置、透明度不变，共采样 %ld 次", (long)samples]);
        require(arrived.count == commands.count && [[NSSet setWithArray:arrived] isEqual:[NSSet setWithArray:commands.allValues]], @"22 项主菜单命令逐一送达且没有重复");
        require(workerFront == 0 && otherFront == 0 && unavailable == 0, @"辅助进程显示和退出截图浮层期间，前台应用始终为宿主");
        [arrived removeAllObjects];
        void (^afterRestore)(void) = ^{
            [arrived removeAllObjects];
            [settings performClose:nil];
            later(^{
                require(!settings.isVisible, @"系统红色按钮关闭设置");
                choose(@"选择区域截图");
                later(^{
                    [center removeObserver:token];
                    require(!settings.isVisible && [arrived isEqual:@[@"area"]], @"设置已关闭时仍可派发截图，窗口保持关闭");
                    choose(@"设置…");
                    later(^{ [self exerciseMenus:settings]; });
                });
            });
        };
        [[settings standardWindowButton:NSWindowMiniaturizeButton] performClick:nil];
        later(^{
            if (!settings.isMiniaturized) {
                // Distinguish an NSH regression from a session that refuses even plain AppKit
                // miniaturization. Report that case separately, never as a passing assertion.
                NSWindow *control = [[NSWindow alloc] initWithContentRect:NSMakeRect(380,300,280,100)
                    styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered defer:NO];
                control.title = @"MyShot 最小化对照窗口";
                [control makeKeyAndOrderFront:nil];
                later(^{
                    require(control.isVisible && [control standardWindowButton:NSWindowMiniaturizeButton].enabled, @"原生对照窗口具有系统最小化控件");
                    [control miniaturize:nil];
                    later(^{
                        if (control.isMiniaturized) require(NO, @"设置窗口无法像原生对照窗口一样最小化");
                        fprintf(stderr,"SKIP 系统未最小化原生对照窗口，未验证最小化、截图与还原\n");
                        [control orderOut:nil];
                        [settings makeKeyAndOrderFront:nil];
                        afterRestore();
                    });
                });
                return;
            }
            require(settings.isMiniaturized, @"系统最小化");
            choose(@"选择区域截图");
            later(^{
                require(settings.isMiniaturized && [arrived isEqual:@[@"area"]], @"最小化时发出截图命令不会重开设置");
                [settings deminiaturize:nil];
                later(^{
                    require(settings.isVisible && !settings.isMiniaturized, @"恢复最小化的设置窗口");
                    afterRestore();
                });
            });
        });
    });
}
+ (void)exerciseMenus:(NSWindow *)settings {
        choose(@"在 Dock 中显示图标");
        later(^{
            require(NSApp.activationPolicy == NSApplicationActivationPolicyAccessory && settings.isVisible, @"隐藏 Dock 后设置窗口保留");
            choose(@"在 Dock 中显示图标");
            later(^{
                require(NSApp.activationPolicy == NSApplicationActivationPolicyRegular && settings.isVisible, @"重新显示 Dock");
                [settings performClose:nil];
                later(^{
                    require(!settings.isVisible, @"关闭设置后应用常驻");
                    choose(@"设置…");
                    later(^{
                        require(settings.isVisible && settings.level == NSNormalWindowLevel, @"通过主菜单重开普通窗口");
                        choose(@"退出 MyShot");
                        later(^{ require(NO, @"主菜单退出超时"); });
                    });
                });
            });
        });
}
@end
