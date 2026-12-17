#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <os/log.h>
#import <string.h>
#import <unistd.h>
#import <notify.h>
#import <mach-o/dyld.h>

static BOOL canWritePath(const char *path) {
    return (path && access(path, W_OK) == 0);
}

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

        BOOL wTmp = canWritePath("/tmp");
        BOOL wVarTmp = canWritePath("/var/tmp");
        BOOL wCaches = canWritePath("/var/mobile/Library/Caches");
        BOOL wMedia = canWritePath("/var/mobile/Media");
        BOOL wNSTmp = canWritePath(tmpDir.UTF8String);

        NSMutableString *report = [NSMutableString string];
        [report appendFormat:@"=== AudioMxdProbe v0.1.1 ===\n"];
        [report appendFormat:@"Process: %@ (pid=%d, uid=%u, euid=%u)\n", procName, (int)pid, (unsigned int)uid, (unsigned int)euid];
        [report appendFormat:@"OS: %@\n", osVer];
        [report appendFormat:@"NSTmp: %@\n", tmpDir];
        [report appendFormat:@"Frameworks: AT=%d CA=%d AVF=%d ME=%d DSP=%d\n",
         hasAudioToolbox ? 1 : 0, hasCoreAudio ? 1 : 0, hasAVFAudio ? 1 : 0, hasMediaExperience ? 1 : 0, hasAudioDSP ? 1 : 0];
        [report appendFormat:@"AudioUnitRender: %d\n", hasAudioUnitRender ? 1 : 0];
        [report appendFormat:@"Access: /tmp(%@) /var/tmp(%@) Caches(%@) Media(%@) NSTmp(%@)\n",
         probeAccess("/tmp"), probeAccess("/var/tmp"), probeAccess("/var/mobile/Library/Caches"),
         probeAccess("/var/mobile/Media"), probeAccess(tmpDir.UTF8String)];

        NSString *fileName = [NSString stringWithFormat:@"audiomxd_probe_%@.txt", procName];
        NSArray<NSString *> *candidates = @[
            [@"/tmp" stringByAppendingPathComponent:fileName],
            [@"/var/tmp" stringByAppendingPathComponent:fileName],
            [tmpDir stringByAppendingPathComponent:fileName],
            [@"/var/mobile/Library/Caches" stringByAppendingPathComponent:fileName],
            [@"/var/mobile/Media" stringByAppendingPathComponent:fileName],
        ];

        BOOL wroteFile = NO;
        for (NSString *path in candidates) {
            NSError *err = nil;
            BOOL ok = [report writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:&err];
            os_log(logger, "[AudioMxdProbe] write %{public}@ ok=%d err=%{public}@", path, ok ? 1 : 0, err.localizedDescription ?: @"none");
            if (ok) {
                wroteFile = YES;
                break;
            }
        }

        uint64_t state = 1ULL; // bit 0: loaded
        if (hasAudioToolbox) state |= (1ULL << 1);
        if (hasCoreAudio) state |= (1ULL << 2);
        if (hasAVFAudio) state |= (1ULL << 3);
        if (hasMediaExperience) state |= (1ULL << 4);
        if (hasAudioDSP) state |= (1ULL << 5);
        if (hasAudioUnitRender) state |= (1ULL << 6);
        if (wTmp) state |= (1ULL << 7);
        if (wVarTmp) state |= (1ULL << 8);
        if (wCaches) state |= (1ULL << 9);
        if (wMedia) state |= (1ULL << 10);
        if (wNSTmp) state |= (1ULL << 11);
        if (wroteFile) state |= (1ULL << 12);
        state |= (((uint64_t)(uint32_t)pid) << 16);

        const char *notifyKey = "com.audioprobe.state.other";
        if ([procName isEqualToString:@"audiomxd"]) {
            notifyKey = "com.audioprobe.state.audiomxd";
        } else if ([procName isEqualToString:@"mediaserverd"]) {
            notifyKey = "com.audioprobe.state.mediaserverd";
        }

        int token = 0;
        if (notify_register_check(notifyKey, &token) == NOTIFY_STATUS_OK) {
            notify_set_state(token, state);
            notify_post(notifyKey);
            notify_cancel(token);
        }

        os_log(logger, "[AudioMxdProbe] Loaded in %{public}@ pid=%d state=0x%llx", procName, (int)pid, (unsigned long long)state);
    }
}
