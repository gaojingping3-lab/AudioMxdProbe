#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <notify.h>

static UIWindow *gProbeWindow = nil;
static BOOL gDidPopupOnDaemonEvent = NO;

static uint64_t readNotifyState(const char *key) {
    int token = 0;
    uint64_t state = 0;
    if (notify_register_check(key, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &state);
        notify_cancel(token);
    }
    return state;
}

static NSString *formatState(NSString *name, uint64_t s) {
    if (s == 0) {
        return [NSString stringWithFormat:@"• %@: 未检测到注入 (state=0)", name];
    }
    uint32_t pid = (uint32_t)((s >> 16) & 0xFFFFFFFFULL);
    int at = (s & (1ULL << 1)) ? 1 : 0;
    int ca = (s & (1ULL << 2)) ? 1 : 0;
    int avf = (s & (1ULL << 3)) ? 1 : 0;
    int me = (s & (1ULL << 4)) ? 1 : 0;
    int dsp = (s & (1ULL << 5)) ? 1 : 0;
    int aur = (s & (1ULL << 6)) ? 1 : 0;
    int wf = (s & (1ULL << 12)) ? 1 : 0;

    NSMutableArray<NSString *> *writable = [NSMutableArray array];
    if (s & (1ULL << 7)) [writable addObject:@"/tmp"];
    if (s & (1ULL << 8)) [writable addObject:@"/var/tmp"];
    if (s & (1ULL << 9)) [writable addObject:@"Caches"];
    if (s & (1ULL << 10)) [writable addObject:@"Media"];
    if (s & (1ULL << 11)) [writable addObject:@"NSTmp"];

    return [NSString stringWithFormat:
            @"• %@: 已注入! PID=%u\n  AudioUnitRender=%d | 写文件=%d\n  框架: AT=%d CA=%d AVF=%d ME=%d DSP=%d\n  可写目录: %@",
            name, pid, aur, wf, at, ca, avf, me, dsp,
            writable.count > 0 ? [writable componentsJoinedByString:@", "] : @"无"];
}

static NSString *findProbeFileText(NSString *procName) {
    NSString *fn = [NSString stringWithFormat:@"audiomxd_probe_%@.txt", procName];
    NSArray<NSString *> *dirs = @[@"/tmp", @"/var/tmp", @"/var/mobile/Library/Caches", @"/var/mobile/Media"];
    for (NSString *d in dirs) {
        NSString *p = [d stringByAppendingPathComponent:fn];
        if ([[NSFileManager defaultManager] fileExistsAtPath:p]) {
            NSString *txt = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
            if (txt.length > 0) {
                return [NSString stringWithFormat:@"[文件 %@]\n%@", p, txt];
            }
        }
    }
    return nil;
}

static NSString *buildProbeSummary(void) {
    uint64_t sAudio = readNotifyState("com.audioprobe.state.audiomxd");
    uint64_t sMedia = readNotifyState("com.audioprobe.state.mediaserverd");
    uint64_t sOther = readNotifyState("com.audioprobe.state.other");

    NSMutableString *msg = [NSMutableString string];
    [msg appendFormat:@"%@\n\n", formatState(@"audiomxd", sAudio)];
    [msg appendFormat:@"%@\n", formatState(@"mediaserverd", sMedia)];
    if (sOther != 0) {
        [msg appendFormat:@"\n%@\n", formatState(@"other", sOther)];
    }

    NSString *f1 = findProbeFileText(@"audiomxd");
    NSString *f2 = findProbeFileText(@"mediaserverd");
    if (f1) [msg appendFormat:@"\n%@", f1];
    if (f2) [msg appendFormat:@"\n%@", f2];
    return msg;
}

static UIWindowScene *findActiveScene(void) {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            if (!fallback) fallback = ws;
            if (ws.activationState == UISceneActivationStateForegroundActive) {
                return ws;
            }
        }
    }
    return fallback;
}

static void dismissProbeWindow(void) {
    if (gProbeWindow) {
        gProbeWindow.hidden = YES;
        gProbeWindow.rootViewController = nil;
        gProbeWindow = nil;
    }
}

static void showProbeAlert(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        dismissProbeWindow();
        UIWindowScene *scene = findActiveScene();
        if (!scene) return;

        NSString *summary = buildProbeSummary();
        UIWindow *win = [[UIWindow alloc] initWithWindowScene:scene];
        win.windowLevel = UIWindowLevelAlert + 50.0;
        win.backgroundColor = [UIColor clearColor];
        UIViewController *vc = [[UIViewController alloc] init];
        vc.view.backgroundColor = [UIColor clearColor];
        win.rootViewController = vc;
        [win makeKeyAndVisible];
        gProbeWindow = win;

        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"AudioMxdProbe v0.1.1"
                                                                       message:summary
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"复制结果" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = summary;
            dismissProbeWindow();
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"刷新检测" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            dismissProbeWindow();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                showProbeAlert();
            });
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            dismissProbeWindow();
        }]];

        [vc presentViewController:alert animated:YES completion:nil];
    });
}

%ctor {
    @autoreleasepool {
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                showProbeAlert();
            });
        }];

        int t1 = 0;
        notify_register_dispatch("com.audioprobe.state.audiomxd", &t1, dispatch_get_main_queue(), ^(int token) {
            if (!gDidPopupOnDaemonEvent && !gProbeWindow) {
                gDidPopupOnDaemonEvent = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    showProbeAlert();
                });
            }
        });

        int t2 = 0;
        notify_register_dispatch("com.audioprobe.state.mediaserverd", &t2, dispatch_get_main_queue(), ^(int token) {
            if (!gDidPopupOnDaemonEvent && !gProbeWindow) {
                gDidPopupOnDaemonEvent = YES;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    showProbeAlert();
                });
            }
        });
    }
}
