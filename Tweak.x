#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>
#import <os/log.h>
#import <string.h>
#import <unistd.h>
#import <stdatomic.h>
#import <mach-o/dyld.h>

typedef void (*MSHookFunction_t)(void *symbol, void *replace, void **result);
typedef OSStatus (*AURender_t)(AudioUnit, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32, AudioBufferList *);
typedef OSStatus (*ACFill_t)(AudioConverterRef, AudioConverterComplexInputDataProc, void *, UInt32 *, AudioBufferList *, AudioStreamPacketDescription *);
typedef OSStatus (*AUSetProp_t)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32);

static AURender_t orig_AudioUnitRender = NULL;
static ACFill_t orig_AudioConverterFillComplexBuffer = NULL;
static AUSetProp_t orig_AudioUnitSetProperty = NULL;

static _Atomic uint64_t gRenderTotal = 0;
static _Atomic uint64_t gRenderBus0 = 0;
static _Atomic uint64_t gRenderBus1 = 0;
static _Atomic uint64_t gRenderBusOther = 0;
static _Atomic uint32_t gRenderLastFrames = 0;
static _Atomic uint32_t gRenderLastCh = 0;
static _Atomic uint32_t gRenderLastBytes = 0;

static _Atomic uint64_t gConvTotal = 0;
static _Atomic uint32_t gConvLastPackets = 0;
static _Atomic uint32_t gConvLastBytes = 0;

static _Atomic uint64_t gSetPropTotal = 0;
static _Atomic uint64_t gSetFmtInCount = 0;
static _Atomic uint64_t gSetFmtOutCount = 0;
static _Atomic uint64_t gSetInputCbCount = 0;
static _Atomic uint64_t gSetRenderCbCount = 0;
static _Atomic uint32_t gInSR = 0;
static _Atomic uint32_t gInCh = 0;
static _Atomic uint32_t gInBits = 0;
static _Atomic uint32_t gInFmt = 0;
static _Atomic uint32_t gOutSR = 0;
static _Atomic uint32_t gOutCh = 0;

static dispatch_source_t gFlushTimer = nil;

static OSStatus hook_AudioUnitRender(AudioUnit inUnit,
                                     AudioUnitRenderActionFlags *ioActionFlags,
                                     const AudioTimeStamp *inTimeStamp,
                                     UInt32 inOutputBusNumber,
                                     UInt32 inNumberFrames,
                                     AudioBufferList *ioData) {
    OSStatus st = orig_AudioUnitRender(inUnit, ioActionFlags, inTimeStamp, inOutputBusNumber, inNumberFrames, ioData);
    atomic_fetch_add_explicit(&gRenderTotal, 1, memory_order_relaxed);
    if (inOutputBusNumber == 0) {
        atomic_fetch_add_explicit(&gRenderBus0, 1, memory_order_relaxed);
    } else if (inOutputBusNumber == 1) {
        atomic_fetch_add_explicit(&gRenderBus1, 1, memory_order_relaxed);
    } else {
        atomic_fetch_add_explicit(&gRenderBusOther, 1, memory_order_relaxed);
    }
    atomic_store_explicit(&gRenderLastFrames, inNumberFrames, memory_order_relaxed);
    if (ioData && ioData->mNumberBuffers > 0) {
        atomic_store_explicit(&gRenderLastCh, ioData->mBuffers[0].mNumberChannels, memory_order_relaxed);
        atomic_store_explicit(&gRenderLastBytes, ioData->mBuffers[0].mDataByteSize, memory_order_relaxed);
    }
    return st;
}

static OSStatus hook_AudioConverterFillComplexBuffer(AudioConverterRef inAudioConverter,
                                                     AudioConverterComplexInputDataProc inInputDataProc,
                                                     void *inInputDataProcUserData,
                                                     UInt32 *ioOutputDataPacketSize,
                                                     AudioBufferList *outOutputData,
                                                     AudioStreamPacketDescription *outPacketDescription) {
    OSStatus st = orig_AudioConverterFillComplexBuffer(inAudioConverter, inInputDataProc, inInputDataProcUserData, ioOutputDataPacketSize, outOutputData, outPacketDescription);
    atomic_fetch_add_explicit(&gConvTotal, 1, memory_order_relaxed);
    if (ioOutputDataPacketSize) {
        atomic_store_explicit(&gConvLastPackets, *ioOutputDataPacketSize, memory_order_relaxed);
    }
    if (outOutputData && outOutputData->mNumberBuffers > 0) {
        atomic_store_explicit(&gConvLastBytes, outOutputData->mBuffers[0].mDataByteSize, memory_order_relaxed);
    }
    return st;
}

static OSStatus hook_AudioUnitSetProperty(AudioUnit inUnit,
                                          AudioUnitPropertyID inID,
                                          AudioUnitScope inScope,
                                          AudioUnitElement inElement,
                                          const void *inData,
                                          UInt32 inDataSize) {
    atomic_fetch_add_explicit(&gSetPropTotal, 1, memory_order_relaxed);
    if (inID == kAudioUnitProperty_StreamFormat && inData && inDataSize >= sizeof(AudioStreamBasicDescription)) {
        const AudioStreamBasicDescription *asbd = (const AudioStreamBasicDescription *)inData;
        if (inElement == 1) {
            atomic_fetch_add_explicit(&gSetFmtInCount, 1, memory_order_relaxed);
            atomic_store_explicit(&gInSR, (uint32_t)asbd->mSampleRate, memory_order_relaxed);
            atomic_store_explicit(&gInCh, asbd->mChannelsPerFrame, memory_order_relaxed);
            atomic_store_explicit(&gInBits, asbd->mBitsPerChannel, memory_order_relaxed);
            atomic_store_explicit(&gInFmt, asbd->mFormatID, memory_order_relaxed);
        } else {
            atomic_fetch_add_explicit(&gSetFmtOutCount, 1, memory_order_relaxed);
            atomic_store_explicit(&gOutSR, (uint32_t)asbd->mSampleRate, memory_order_relaxed);
            atomic_store_explicit(&gOutCh, asbd->mChannelsPerFrame, memory_order_relaxed);
        }
    } else if (inID == kAudioOutputUnitProperty_SetInputCallback) {
        atomic_fetch_add_explicit(&gSetInputCbCount, 1, memory_order_relaxed);
    } else if (inID == kAudioUnitProperty_SetRenderCallback) {
        atomic_fetch_add_explicit(&gSetRenderCbCount, 1, memory_order_relaxed);
    }
    return orig_AudioUnitSetProperty(inUnit, inID, inScope, inElement, inData, inDataSize);
}

static MSHookFunction_t findHookFunction(NSString **foundInOut) {
    void *fn = dlsym(RTLD_DEFAULT, "MSHookFunction");
    if (fn) {
        if (foundInOut) *foundInOut = @"RTLD_DEFAULT";
        return (MSHookFunction_t)fn;
    }
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (strstr(name, "ellekit") || strstr(name, "substrate") || strstr(name, "Substrate") || strstr(name, "substitute")) {
            void *h = dlopen(name, RTLD_NOLOAD | RTLD_NOW);
            if (h) {
                fn = dlsym(h, "MSHookFunction");
                if (fn) {
                    if (foundInOut) *foundInOut = [NSString stringWithUTF8String:name];
                    return (MSHookFunction_t)fn;
                }
            }
        }
    }
    if (foundInOut) *foundInOut = @"NOT_FOUND";
    return NULL;
}

static NSString *collectAudioImages(void) {
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (strstr(name, "Audio") || strstr(name, "MediaExperience") || strstr(name, "Voice")) {
            NSString *base = [[NSString stringWithUTF8String:name] lastPathComponent];
            if (base.length > 0 && ![list containsObject:base]) {
                [list addObject:base];
            }
        }
    }
    return [list componentsJoinedByString:@", "];
}

%ctor {
    @autoreleasepool {
        NSString *procName = [[NSProcessInfo processInfo] processName] ?: @"unknown";
        pid_t pid = getpid();
        os_log_t logger = os_log_create("com.audioprobe.diag", "stage2");

        NSString *hookSrc = @"none";
        MSHookFunction_t hookFn = findHookFunction(&hookSrc);

        int hookedRender = 0, hookedConv = 0, hookedProp = 0;
        if (hookFn) {
            void *pRender = dlsym(RTLD_DEFAULT, "AudioUnitRender");
            if (pRender) {
                hookFn(pRender, (void *)hook_AudioUnitRender, (void **)&orig_AudioUnitRender);
                hookedRender = (orig_AudioUnitRender != NULL) ? 1 : 0;
            }
            void *pConv = dlsym(RTLD_DEFAULT, "AudioConverterFillComplexBuffer");
            if (pConv) {
                hookFn(pConv, (void *)hook_AudioConverterFillComplexBuffer, (void **)&orig_AudioConverterFillComplexBuffer);
                hookedConv = (orig_AudioConverterFillComplexBuffer != NULL) ? 1 : 0;
            }
            void *pProp = dlsym(RTLD_DEFAULT, "AudioUnitSetProperty");
            if (pProp) {
                hookFn(pProp, (void *)hook_AudioUnitSetProperty, (void **)&orig_AudioUnitSetProperty);
                hookedProp = (orig_AudioUnitSetProperty != NULL) ? 1 : 0;
            }
        }

        NSString *audioImgs = collectAudioImages();
        NSString *outPath = [NSString stringWithFormat:@"/tmp/audiomxd_stage2_%@.txt", procName];

        os_log(logger, "[AudioMxdProbe v0.2.0] proc=%{public}@ pid=%d hookSrc=%{public}@ hooks=%d/%d/%d",
               procName, (int)pid, hookSrc, hookedRender, hookedConv, hookedProp);

        __block uint64_t lastSig = UINT64_MAX;
        dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
        gFlushTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, q);
        dispatch_source_set_timer(gFlushTimer, DISPATCH_TIME_NOW, (uint64_t)(1.5 * NSEC_PER_SEC), (uint64_t)(0.3 * NSEC_PER_SEC));
        dispatch_source_set_event_handler(gFlushTimer, ^{
            @autoreleasepool {
                uint64_t rTot = atomic_load_explicit(&gRenderTotal, memory_order_relaxed);
                uint64_t r0 = atomic_load_explicit(&gRenderBus0, memory_order_relaxed);
                uint64_t r1 = atomic_load_explicit(&gRenderBus1, memory_order_relaxed);
                uint64_t rO = atomic_load_explicit(&gRenderBusOther, memory_order_relaxed);
                uint64_t cTot = atomic_load_explicit(&gConvTotal, memory_order_relaxed);
                uint64_t pTot = atomic_load_explicit(&gSetPropTotal, memory_order_relaxed);
                uint64_t sig = rTot ^ (cTot << 1) ^ (pTot << 2) ^ (r1 << 3);
                if (sig == lastSig) return;
                lastSig = sig;

                NSMutableString *s = [NSMutableString string];
                [s appendFormat:@"v0.2.0 | proc=%@ pid=%d\n", procName, (int)pid];
                [s appendFormat:@"hookFn=%@ | hooked(Render/Conv/Prop)=%d/%d/%d\n", [hookSrc lastPathComponent], hookedRender, hookedConv, hookedProp];
                [s appendFormat:@"Render=%llu (Bus0=%llu Bus1=%llu Other=%llu) lastF=%u ch=%u B=%u\n",
                 rTot, r0, r1, rO,
                 atomic_load_explicit(&gRenderLastFrames, memory_order_relaxed),
                 atomic_load_explicit(&gRenderLastCh, memory_order_relaxed),
                 atomic_load_explicit(&gRenderLastBytes, memory_order_relaxed)];
                [s appendFormat:@"Conv=%llu lastPkt=%u B=%u\n",
                 cTot,
                 atomic_load_explicit(&gConvLastPackets, memory_order_relaxed),
                 atomic_load_explicit(&gConvLastBytes, memory_order_relaxed)];
                [s appendFormat:@"SetProp=%llu fmtIn=%llu fmtOut=%llu inCb=%llu renCb=%llu\n",
                 pTot,
                 atomic_load_explicit(&gSetFmtInCount, memory_order_relaxed),
                 atomic_load_explicit(&gSetFmtOutCount, memory_order_relaxed),
                 atomic_load_explicit(&gSetInputCbCount, memory_order_relaxed),
                 atomic_load_explicit(&gSetRenderCbCount, memory_order_relaxed)];
                [s appendFormat:@"InFmt: sr=%u ch=%u bits=%u id=0x%08x | OutFmt: sr=%u ch=%u\n",
                 atomic_load_explicit(&gInSR, memory_order_relaxed),
                 atomic_load_explicit(&gInCh, memory_order_relaxed),
                 atomic_load_explicit(&gInBits, memory_order_relaxed),
                 atomic_load_explicit(&gInFmt, memory_order_relaxed),
                 atomic_load_explicit(&gOutSR, memory_order_relaxed),
                 atomic_load_explicit(&gOutCh, memory_order_relaxed)];
                [s appendFormat:@"AudioImgs: %@\n", audioImgs];

                [s writeToFile:outPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            }
        });
        dispatch_resume(gFlushTimer);
    }
}
