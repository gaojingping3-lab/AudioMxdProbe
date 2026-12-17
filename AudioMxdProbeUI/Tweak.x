#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

static UIWindow *gPillWindow = nil;
static UIWindow *gAlertWindow = nil;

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

static NSString *readStage2Report(void) {
    NSArray<NSString *> *paths = @[
        @"/tmp/audiomxd_stage2_mediaserverd.txt",
        @"/tmp/audiomxd_stage2_audiomxd.txt",
    ];
    NSMutableString *out = [NSMutableString string];
    for (NSString *p in paths) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:p]) {
            NSString *txt = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
            if (txt.length > 0) {
                [out appendFormat:@"%@\n", txt];
            }
        }
    }
    if (out.length == 0) {
        return @"暂未检测到 stage2 日志文件。\n请先确认已点过「回光返照」重启用户空间，再打开语音备忘录或抖音录 2 秒声音后点「刷新」。";
    }
    return out;
}

static void dismissAlertWindow(void) {
    if (gAlertWindow) {
        gAlertWindow.hidden = YES;
        gAlertWindow.rootViewController = nil;
        gAlertWindow = nil;
    }
}

static void showStage2Alert(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        dismissAlertWindow();
        UIWindowScene *scene = findActiveScene();
        if (!scene) return;

        NSString *report = readStage2Report();
        UIWindow *win = [[UIWindow alloc] initWithWindowScene:scene];
        win.windowLevel = UIWindowLevelAlert + 50.0;
        win.backgroundColor = [UIColor clearColor];
        UIViewController *vc = [[UIViewController alloc] init];
        vc.view.backgroundColor = [UIColor clearColor];
        win.rootViewController = vc;
        [win makeKeyAndVisible];
        gAlertWindow = win;

        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"音频水表 v0.2.0"
                                                                       message:report
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"复制结果" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [UIPasteboard generalPasteboard].string = report;
            dismissAlertWindow();
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"刷新读数" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            dismissAlertWindow();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                showStage2Alert();
            });
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"隐藏浮标" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
            dismissAlertWindow();
            if (gPillWindow) gPillWindow.hidden = YES;
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
            dismissAlertWindow();
        }]];

        [vc presentViewController:alert animated:YES completion:nil];
    });
}

@interface ProbePillController : UIViewController
@end

@implementation ProbePillController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.frame = CGRectMake(0, 0, 44, 44);
    btn.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.72];
    btn.layer.cornerRadius = 22.0;
    btn.layer.borderWidth = 1.0;
    btn.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.35].CGColor;
    [btn setTitle:@"测" forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [btn addTarget:self action:@selector(onTap) forControlEvents:UIControlEventTouchUpInside];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
    [btn addGestureRecognizer:pan];
    [self.view addSubview:btn];
}

- (void)onTap {
    showStage2Alert();
}

- (void)onPan:(UIPanGestureRecognizer *)g {
    if (!gPillWindow) return;
    CGPoint delta = [g translationInView:gPillWindow];
    [g setTranslation:CGPointZero inView:gPillWindow];
    CGRect f = gPillWindow.frame;
    CGRect sb = [UIScreen mainScreen].bounds;
    f.origin.x = MAX(4, MIN(sb.size.width - f.size.width - 4, f.origin.x + delta.x));
    f.origin.y = MAX(48, MIN(sb.size.height - f.size.height - 48, f.origin.y + delta.y));
    gPillWindow.frame = f;
}
@end

static void setupFloatingPill(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gPillWindow) return;
        UIWindowScene *scene = findActiveScene();
        if (!scene) return;
        CGRect sb = [UIScreen mainScreen].bounds;
        UIWindow *w = [[UIWindow alloc] initWithWindowScene:scene];
        w.frame = CGRectMake(sb.size.width - 52, 220, 44, 44);
        w.windowLevel = UIWindowLevelAlert + 40.0;
        w.backgroundColor = [UIColor clearColor];
        w.rootViewController = [[ProbePillController alloc] init];
        w.hidden = NO;
        gPillWindow = w;
    });
}

%ctor {
    @autoreleasepool {
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(NSNotification *note) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                setupFloatingPill();
            });
        }];
    }
}
