#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <os/log.h>
#import <string.h>
#import <unistd.h>
#import <mach-o/dyld.h>

static NSString *probeAccess(const char *path) {
    if (!path) return @"null";
    BOOL r = (access(path, R_OK) == 0);
    BOOL w = (access(path, W_OK) == 0);
    return [NSString stringWithFormat:@"R=%d W=%d", r ? 1 : 0, w ? 1 : 0];
}

static BOOL isImageLoaded(const char *substr) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, substr) != NULL) {
            return YES;
        }
    }
    return NO;
}

%ctor {
    @autoreleasepool {
        os_log_t logger = os_log_create("com.audioprobe.diag", "loader");

        NSString *procName = [[NSProcessInfo processInfo] processName] ?: @"unknown";
        NSString *osVer = [[NSProcessInfo processInfo] operatingSystemVersionString] ?: @"unknown";
        pid_t pid = getpid();
        uid_t uid = getuid();
        uid_t euid = geteuid();
        NSString *tmpDir = NSTemporaryDirectory() ?: @"";

        BOOL hasAudioUnitRender = (dlsym(RTLD_DEFAULT, "AudioUnitRender") != NULL);
        BOOL hasAudioToolbox = isImageLoaded("AudioToolbox");
        BOOL hasCoreAudio = isImageLoaded("CoreAudio");
        BOOL hasAVFAudio = isImageLoaded("AVFAudio");
        BOOL hasMediaExperience = isImageLoaded("MediaExperience");
        BOOL hasAudioDSP = isImageLoaded("AudioDSP");

        NSMutableString *report = [NSMutableString string];
        [report appendFormat:@"=== AudioMxdProbe Stage 1 (Read-Only) ===\n"];
        [report appendFormat:@"Timestamp: %@\n", [NSDate date]];
        [report appendFormat:@"Process: %@ (pid=%d, uid=%u, euid=%u)\n", procName, (int)pid, (unsigned int)uid, (unsigned int)euid];
        [report appendFormat:@"OS: %@\n", osVer];
        [report appendFormat:@"NSTemporaryDirectory: %@\n", tmpDir];
        [report appendFormat:@"Loaded frameworks: AudioToolbox=%d CoreAudio=%d AVFAudio=%d MediaExperience=%d AudioDSP=%d\n",
         hasAudioToolbox ? 1 : 0, hasCoreAudio ? 1 : 0, hasAVFAudio ? 1 : 0, hasMediaExperience ? 1 : 0, hasAudioDSP ? 1 : 0];
        [report appendFormat:@"Symbol AudioUnitRender present: %d\n", hasAudioUnitRender ? 1 : 0];
        [report appendFormat:@"Access checks:\n"];
        [report appendFormat:@"  /tmp => %@\n", probeAccess("/tmp")];
        [report appendFormat:@"  /var/tmp => %@\n", probeAccess("/var/tmp")];
        [report appendFormat:@"  /var/mobile/Media => %@\n", probeAccess("/var/mobile/Media")];
        [report appendFormat:@"  /var/mobile/Library/Caches => %@\n", probeAccess("/var/mobile/Library/Caches")];
        [report appendFormat:@"  NSTemporaryDirectory => %@\n", probeAccess(tmpDir.UTF8String)];

        NSString *fileName = [NSString stringWithFormat:@"audiomxd_probe_%@.txt", procName];
        NSArray<NSString *> *candidates = @[
            [@"/tmp" stringByAppendingPathComponent:fileName],
            [@"/var/tmp" stringByAppendingPathComponent:fileName],
            [tmpDir stringByAppendingPathComponent:fileName],
            [@"/var/mobile/Library/Caches" stringByAppendingPathComponent:fileName],
            [@"/var/mobile/Media" stringByAppendingPathComponent:fileName],
        ];

        for (NSString *path in candidates) {
            NSError *err = nil;
            BOOL ok = [report writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:&err];
            os_log(logger, "[AudioMxdProbe] write %{public}@ ok=%d err=%{public}@", path, ok ? 1 : 0, err.localizedDescription ?: @"none");
            if (ok) {
                break;
            }
        }

        os_log(logger, "[AudioMxdProbe] Loaded in %{public}@ pid=%d AudioUnitRender=%d", procName, (int)pid, hasAudioUnitRender ? 1 : 0);
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFSTR("com.audioprobe.loaded"),
            NULL,
            NULL,
            true
        );
    }
}
