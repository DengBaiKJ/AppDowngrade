#import "bridging_header.h"
#import "bulk_session_lease.h"
#import "demo_target.h"
#import "remotecall/duo_milestone.h"
#import "remotecall/duo_worker_io.h"
#import "krw.h"
#import "krw_private.h"
#import "krw_internal.h"
#import "krw_api_internal.h"
#import "rc_compat.h"
#import "remotecall.h"

#import <mach-o/loader.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <UIKit/UIKit.h>

static void DemoLog(NSString *line)
{
    NSLog(@"[Demo] %@", line);
    static NSFileHandle *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSHomeDirectory()
            stringByAppendingPathComponent:@"Documents/Demo.log"];
        [NSFileManager.defaultManager createFileAtPath:path
                                              contents:nil
                                            attributes:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:path];
        [handle seekToEndOfFile];
    });

    NSData *data = [[line stringByAppendingString:@"\n"]
        dataUsingEncoding:NSUTF8StringEncoding];
    @try {
        [handle writeData:data];
    } @catch (__unused NSException *exception) {
    }
}

static void ReportRemoteCallStage(void (^report)(DemoPhase), NSInteger stage)
{
    switch (stage) {
        case 0: report(DemoPhaseFind); break;
        case 1: report(DemoPhaseRemoteCall); break;
        case 2: report(DemoPhaseRemoteCall2); break;
        case 3: report(DemoPhaseRemoteCall3); break;
        default: break;
    }
}

static BOOL RunDuoOperation(BOOL runOverlay,
                            void (^report)(DemoPhase),
                            pid_t *remotePID)
{
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });

    RCDuoWorkerIO io = {.fd = -1};
    NSError *error = nil;
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
    BOOL passed = NO;
    if (attached && runOverlay) {
        passed = krw_duo_remote_call(^(NSInteger stage) {
            if (report) ReportRemoteCallStage(report, stage);
        }, ^(NSString *line) {
            DemoLog(line);
        }, &error);
    } else if (attached) {
        passed = krw_duo_getpid(remotePID, ^(NSString *line) {
            DemoLog(line);
        }, &error);
    }

    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed) {
        DemoLog([NSString stringWithFormat:@"Duo %@ failed: %@",
            runOverlay ? @"RemoteCall" : @"getpid",
            error.localizedDescription ?: @"unknown error"]);
    }
    return passed;
}

static BOOL RunDuo(void (^report)(DemoPhase))
{
    return RunDuoOperation(YES, report, NULL);
}

static BOOL RunLegacy(void (^report)(DemoPhase))
{
    if (!rc_compat_init()) {
        DemoLog(@"legacy compatibility layout is unavailable");
        return NO;
    }

    NSString *error = nil;
    if (!RCBulkSessionBegin(&error)) {
        DemoLog([NSString stringWithFormat:
            @"bulk session begin failed; reboot before retrying: %@", error]);
        return NO;
    }

    int status = rc_run(^(NSInteger stage) {
        ReportRemoteCallStage(report, stage);
    });

    NSString *endError = nil;
    if (!RCBulkSessionEnd(&endError)) {
        DemoLog([NSString stringWithFormat:
            @"bulk session end failed; reboot before retrying: %@", endError]);
        return NO;
    }
    if (status != 0) {
        DemoLog([NSString stringWithFormat:@"RemoteCall failed: %d", status]);
        return NO;
    }
    return YES;
}

void KRWSelfTestRun(void (^completion)(BOOL))
{
    void (^finish)(BOOL) = [completion copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL passed = NO;
        KRWInfo info = {0};
        NSString *layoutError = nil;
        uint32_t magic = 0;
        const RCDemoLayout *layout = NULL;
        int status = krw_init(^(NSString *line) {
            DemoLog(line);
        });
        if (status != KRWStatusOK) {
            DemoLog([NSString stringWithFormat:
                @"KRW SELFTEST init failed: %@", krw_last_error()]);
            goto cleanup;
        }

        info = krw_info();
        if (!krw_uses_socket_carrier()) {
            DemoLog(@"KRW SELFTEST socket carrier is not active");
            goto cleanup;
        }
        if (krw_kreadbuf(info.kernelBase, &magic, sizeof(magic)) !=
                KRWStatusOK || magic != MH_MAGIC_64) {
            DemoLog([NSString stringWithFormat:
                @"KRW SELFTEST kernel header read failed: magic=%#x error=%@",
                magic, krw_last_error()]);
            goto cleanup;
        }
        if (!RCDemoResolveTarget(&layoutError) ||
            !(layout = RCDemoCurrentLayout())) {
            DemoLog([NSString stringWithFormat:
                @"KRW SELFTEST layout failed: %@",
                layoutError ?: @"unknown error"]);
            goto cleanup;
        }
        DemoLog([NSString stringWithFormat:
            @"KRW SELFTEST PASS va=%u tro=%#x ast=%#x ctid=%#x guard=%#x action=%#x carrier=socket",
            layout->kernel_va_bits, layout->thread_t_tro,
            layout->thread_ast, layout->thread_ctid,
            layout->task_exc_guard, layout->exception_action_size]);
        passed = YES;

cleanup:;
        int cleanupStatus = krw_deinit();
        if (cleanupStatus != KRWStatusOK) {
            DemoLog([NSString stringWithFormat:
                @"KRW SELFTEST cleanup failed: %@", krw_last_error()]);
            passed = NO;
        }
        finish(passed);
    });
}

void RCGetPIDSelfTestRun(void (^completion)(BOOL))
{
    void (^finish)(BOOL) = [completion copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL passed = NO;
        NSString *layoutError = nil;
        pid_t remotePID = -1;
        int status = krw_init(^(NSString *line) {
            DemoLog(line);
        });
        if (status != KRWStatusOK) {
            DemoLog([NSString stringWithFormat:
                @"RC GETPID init failed: %@", krw_last_error()]);
            goto cleanup;
        }

        if (!RCDemoResolveTarget(&layoutError) ||
            RCDemoCurrentTarget() != RCDemoTargetDuo) {
            DemoLog([NSString stringWithFormat:
                @"RC GETPID layout failed: %@",
                layoutError ?: @"42-bit Duo layout is unavailable"]);
            goto cleanup;
        }

        passed = RunDuoOperation(NO, nil, &remotePID);
        if (passed) {
            DemoLog([NSString stringWithFormat:
                @"RC GETPID SELFTEST PASS pid=%d carrier=socket", remotePID]);
        }

cleanup:;
        if (krw_duo_worker_io_quarantined()) {
            DemoLog(@"RC GETPID cleanup quarantined the worker; app retained and reboot required");
            return;
        }
        int cleanupStatus = krw_deinit();
        if (cleanupStatus != KRWStatusOK) {
            DemoLog([NSString stringWithFormat:
                @"RC GETPID cleanup failed: %@", krw_last_error()]);
            passed = NO;
        }
        finish(passed);
    });
}

void RemoteCallRun(void (^phase)(DemoPhase))
{
    void (^report)(DemoPhase) = [phase copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        report(DemoPhaseKASLR);
        int status = krw_init(^(NSString *line) {
            DemoLog(line);
            if ([line containsString:@"KASLR RESOLVED"] ||
                [line containsString:@"KASLR CACHE HIT"]) {
                report(DemoPhaseExploit);
            }
        });
        if (status != KRWStatusOK) {
            DemoLog([NSString stringWithFormat:@"krw_init failed: %@",
                krw_last_error()]);
            int cleanup = krw_deinit();
            if (cleanup != KRWStatusOK) {
                DemoLog([NSString stringWithFormat:
                    @"KRW cleanup after initialization failure failed: %@",
                    krw_last_error()]);
            }
            report(DemoPhaseFailed);
            return;
        }

        KRWInfo info = krw_info();
        DemoLog([NSString stringWithFormat:@"krw ready slide=%#llx base=%#llx",
            info.kernelSlide, info.kernelBase]);

        NSString *layoutError = nil;
        if (!RCDemoResolveTarget(&layoutError)) {
            DemoLog([NSString stringWithFormat:
                @"RemoteCall layout resolution failed: %@",
                layoutError ?: @"unknown error"]);
            krw_deinit();
            report(DemoPhaseFailed);
            return;
        }

        RCDemoTarget target = RCDemoCurrentTarget();
        BOOL duoRemoteCall = target == RCDemoTargetDuo;
        const RCDemoLayout *layout = RCDemoCurrentLayout();
        DemoLog([NSString stringWithFormat:
            @"RemoteCall layout=%@ va=%u proc_ro=%#x task=%#x threads=%#x "
             "tro=%#x ast=%#x ctid=%#x guard=%#x ipc=%#x/%#x/%#x name=%#x(%u)",
            duoRemoteCall ? @"duo" : @"legacy", layout->kernel_va_bits,
            layout->proc_ro, layout->proc_ro_task, layout->task_threads,
            layout->thread_t_tro, layout->thread_ast, layout->thread_ctid,
            layout->task_exc_guard, layout->task_itk_space,
            layout->ipc_space_table,
            layout->ipc_port_kobject, layout->proc_name[0],
            layout->proc_name_count]);

        pid_t springBoardPID = RCDemoPIDForName("SpringBoard");
        if (springBoardPID <= 1) {
            DemoLog(@"SpringBoard process lookup failed");
            krw_deinit();
            report(DemoPhaseFailed);
            return;
        }
        DemoLog([NSString stringWithFormat:@"SpringBoard pid=%d",
            springBoardPID]);

        if (!duoRemoteCall && !RCBulkSessionAdmit(&layoutError)) {
            DemoLog(layoutError ?: @"bulk session admission failed");
            krw_deinit();
            report(DemoPhaseFailed);
            return;
        }

        BOOL passed = duoRemoteCall ? RunDuo(report) : RunLegacy(report);
        // Demo suspends and exits after Done. Restore the socket's six kernel
        // queue words before that exit; closing the live socket cannot do it.
        if (duoRemoteCall && krw_duo_worker_io_quarantined()) {
            DemoLog(
                @"KRW cleanup skipped because RemoteCall retained an unsafe worker");
            passed = NO;
        } else if (!duoRemoteCall && rc_session_unsafe()) {
            DemoLog(
                @"KRW cleanup skipped because RemoteCall retained an unsafe mutex; reboot required");
            passed = NO;
        } else {
            int cleanup = krw_deinit();
            if (cleanup != KRWStatusOK) {
                DemoLog([NSString stringWithFormat:@"KRW cleanup failed: %@",
                    krw_last_error()]);
                passed = NO;
            }
        }
        report(passed ? DemoPhaseDone : DemoPhaseFailed);
    });
}

// ---------------------------------------------------------------------------
// Standalone AppDowngrade support: persistent Terminus session, Duo worker
// setup, and private LSApplicationWorkspace enumeration.
// ---------------------------------------------------------------------------

#import <dlfcn.h>
#import <sys/sysctl.h>

static dispatch_queue_t DGCtrlQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.yg.appdowngrade.control",
                                      DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static NSError *DGError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"com.yg.appdowngrade"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey:
                                          message ?: @"unknown error"}];
}

static BOOL DGEnsureKernel(krw_log_block_t logger, NSError **error) {
    if (!krw_is_ready()) {
        NSDate *initStart = [NSDate date];
        int status = krw_init(logger);
        NSTimeInterval initElapsed = -[initStart timeIntervalSinceNow];
        if (logger) logger([NSString stringWithFormat:
            @"DG kernel: krw_init took %.1fs", initElapsed]);
        if (status != KRWStatusOK) {
            if (error) *error = DGError(status,
                krw_last_error() ?: @"Terminus initialization failed");
            return NO;
        }
    }
    if (!RCDemoCurrentLayout()) {
        NSString *layoutError = nil;
        BOOL held = krw_uses_socket_carrier() &&
            krw_socket_arm_hold_begin() == KRWStatusOK;
        BOOL resolved = RCDemoResolveTarget(&layoutError);
        if (held) (void)krw_socket_arm_hold_end();
        if (!resolved) {
            if (error) *error = DGError(1,
                layoutError ?: @"RemoteCall layout resolution failed");
            return NO;
        }
    }
    if (RCDemoCurrentTarget() != RCDemoTargetDuo) {
        if (error) *error = DGError(2,
            @"Current device is not a supported Duo RemoteCall target");
        return NO;
    }
    if (!krw_duo_remotecall_milestone_is_supported()) {
        if (error) *error = DGError(3,
            @"Duo RemoteCall layout is unavailable");
        return NO;
    }
    return YES;
}

// Starts the authenticated worker for one RemoteCall operation and tears it
// down afterwards. The Terminus KRW session itself stays alive.
static int gDGWorkerActive = 0;

BOOL DGWorkerOperationActive(void) {
    return __atomic_load_n(&gDGWorkerActive, __ATOMIC_SEQ_CST) > 0;
}

BOOL DGWorkerOperationQuarantined(void) {
    return krw_duo_worker_io_quarantined();
}

static BOOL DGWorkerOperation(krw_log_block_t logger,
                              BOOL (^operation)(NSError **operationError),
                              NSError **errorOut) {
    __atomic_fetch_add(&gDGWorkerActive, 1, __ATOMIC_SEQ_CST);
    // While a RemoteCall is running, keep the app running briefly if the user
    // locks the screen or switches away: interrupting a TRO mid-flight rotates
    // SpringBoard's thread_ro and quarantines the Duo worker until reboot.
    __block UIBackgroundTaskIdentifier bgTask = UIBackgroundTaskInvalid;
    void (^beginBackgroundTask)(void) = ^{
        bgTask = [[UIApplication sharedApplication]
            beginBackgroundTaskWithName:@"DGRemoteCall" expirationHandler:^{
                if (bgTask != UIBackgroundTaskInvalid) {
                    [[UIApplication sharedApplication] endBackgroundTask:bgTask];
                    bgTask = UIBackgroundTaskInvalid;
                }
            }];
    };
    if ([NSThread isMainThread]) beginBackgroundTask();
    else dispatch_sync(dispatch_get_main_queue(), beginBackgroundTask);
    NSError *error = nil;
    RCDuoWorkerIOPrepareLocalToken();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RCDuoWorkerIOServer();
    });

    RCDuoWorkerIO io = {.fd = -1};
    BOOL connected = RCDuoWorkerIOConnect(&io, NULL, &error);
    BOOL attached = connected && krw_duo_attach_worker_io(&io, &error);
    BOOL passed = NO;
    if (attached && operation) {
        // Hold the socket queue armed for the whole RemoteCall operation.
        // The RC phases begin/end their own nested holds, but the gaps between
        // them would otherwise re-arm per public read/write; each re-arm does
        // an ANE max write that queues a 1.5s-delayed unload ticket, which the
        // next transport quiesce then waits for. One outer hold keeps the
        // carrier armed across the operation (nested holds are reference
        // counted, and the queue is parked when the outermost hold ends).
        BOOL held = krw_uses_socket_carrier() &&
            krw_socket_arm_hold_begin() == KRWStatusOK;
        passed = operation(&error);
        if (held) (void)krw_socket_arm_hold_end();
    }
    if (attached) krw_duo_detach_worker_io();
    if (io.fd >= 0 && !krw_duo_worker_io_quarantined()) {
        RCDuoWorkerIOQuiesce(&io, NULL);
        RCDuoWorkerIOClose(&io);
    }
    if (!passed && !error) {
        error = DGError(4, @"RemoteCall worker operation failed");
    }
    if (logger && !passed) {
        logger([NSString stringWithFormat:@"Duo worker failed: %@",
            error.localizedDescription ?: @"unknown"]);
    }
    if (errorOut) *errorOut = error;
    void (^endBackgroundTask)(void) = ^{
        if (bgTask != UIBackgroundTaskInvalid) {
            [[UIApplication sharedApplication] endBackgroundTask:bgTask];
            bgTask = UIBackgroundTaskInvalid;
        }
    };
    if ([NSThread isMainThread]) endBackgroundTask();
    else dispatch_async(dispatch_get_main_queue(), endBackgroundTask);
    __atomic_fetch_sub(&gDGWorkerActive, 1, __ATOMIC_SEQ_CST);
    return passed;
}

void DGKernelInit(void (^log)(NSString *), void (^done)(BOOL, NSString *)) {
    void (^logger)(NSString *) = log ? [log copy] : nil;
    void (^finish)(BOOL, NSString *) = done ? [done copy] : nil;
    dispatch_async(DGCtrlQueue(), ^{
        NSError *error = nil;
        BOOL passed = DGEnsureKernel(logger, &error);
        NSString *message = @"";
        if (passed) {
            KRWInfo info = krw_info();
            message = [NSString stringWithFormat:
                @"Kernel ready. slide=%#llx base=%#llx",
                info.kernelSlide, info.kernelBase];
            if (logger) logger(message);
        } else {
            message = error.localizedDescription ?: @"Kernel init failed";
            if (logger) logger(message);
        }
        if (finish) finish(passed, message);
    });
}

void DGKernelDeinit(void (^done)(BOOL, NSString *)) {
    void (^finish)(BOOL, NSString *) = done ? [done copy] : nil;
    dispatch_async(DGCtrlQueue(), ^{
        if (krw_duo_worker_io_quarantined()) {
            if (finish) finish(NO,
                @"Unsafe worker state retained; reboot before another try");
            return;
        }
        int status = KRWStatusOK;
        if (krw_is_ready()) status = krw_deinit();
        BOOL passed = status == KRWStatusOK;
        if (finish) finish(passed, passed ? @"Kernel session released" :
            (krw_last_error() ?: @"Kernel cleanup failed"));
    });
}

void DGTestRemoteCall(void (^log)(NSString *),
                      void (^done)(BOOL, NSString *)) {
    void (^logger)(NSString *) = log ? [log copy] : nil;
    void (^finish)(BOOL, NSString *) = done ? [done copy] : nil;
    dispatch_async(DGCtrlQueue(), ^{
        NSError *error = nil;
        BOOL passed = DGEnsureKernel(logger, &error);
        __block pid_t springBoardPID = -1;
        if (passed) {
            passed = DGWorkerOperation(logger, ^BOOL(NSError **operationError) {
                return krw_duo_getpid(&springBoardPID, logger, operationError);
            }, &error);
        }
        NSString *message = passed ?
            [NSString stringWithFormat:
                @"RemoteCall OK. SpringBoard pid=%d", springBoardPID] :
            (error.localizedDescription ?: @"RemoteCall test failed");
        if (logger) logger(message);
        if (finish) finish(passed, message);
    });
}

void DGStartDowngrade(int64_t trackId, int64_t versionId,
                      NSString *bundleID, BOOL installed,
                      void (^log)(NSString *),
                      void (^done)(BOOL, NSString *)) {
    void (^logger)(NSString *) = log ? [log copy] : nil;
    void (^finish)(BOOL, NSString *) = done ? [done copy] : nil;
    NSString *targetBundle = [bundleID copy];
    BOOL targetInstalled = installed;
    dispatch_async(DGCtrlQueue(), ^{
        NSError *error = nil;
        BOOL passed = DGEnsureKernel(logger, &error);
        if (passed && targetBundle.length == 0) {
            error = DGError(5, @"降级请求缺少 bundle ID");
            passed = NO;
        }
        if (passed) {
            NSString *buy = [NSString stringWithFormat:
                @"adamId=%lld externalVersionId=%lld bundle=%@ installed=%d",
                (long long)trackId, (long long)versionId, targetBundle,
                targetInstalled ? 1 : 0];
            if (logger) logger([NSString stringWithFormat:
                @"Submitting StoreKitUI %@: %@",
                targetInstalled ? @"downgrade" : @"install", buy]);
            passed = DGWorkerOperation(logger, ^BOOL(NSError **operationError) {
                if (targetInstalled) {
                    return krw_duo_downgrade_app(trackId, versionId, logger,
                                                 operationError);
                }
                return krw_duo_install_app(trackId, versionId, logger,
                                           operationError);
            }, &error);
        }
        NSString *message = nil;
        if (passed) {
            message = targetInstalled
                ? @"StoreKitUI 请求已提交；若系统弹出确认页，需要完成 App Store 授权。"
                : @"安装请求已提交；App Store 将下载所选版本。";
        } else {
            message = error.localizedDescription ?: @"Downgrade request failed";
        }
        if (logger) logger(message);
        if (finish) finish(passed, message);
    });
}

static id DGCall0(id object, NSString *selectorName) {
    if (!object || !selectorName.length) return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (!selector || ![object respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id DGCall1(id object, NSString *selectorName, uintptr_t argument) {
    if (!object || !selectorName.length) return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (!selector || ![object respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL, uintptr_t))objc_msgSend)(
            object, selector, argument);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSString *DGStringValue(id object, NSString *selectorName) {
    id value = DGCall0(object, selectorName);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static NSNumber *DGNumberValue(id object, NSString *selectorName) {
    id value = DGCall0(object, selectorName);
    if ([value isKindOfClass:NSNumber.class]) return value;
    if ([value isKindOfClass:NSString.class]) {
        long long parsed = [value longLongValue];
        if (parsed != 0) return @(parsed);
    }
    return nil;
}

NSArray<NSDictionary *> *DGInstalledApps(void) {
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    NSString *ownBundle = NSBundle.mainBundle.bundleIdentifier;
    @try {
        // LSApplicationWorkspace lives in MobileCoreServices (private).
        dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices",
               RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices",
               RTLD_NOW);
        Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
        id workspace = DGCall0((id)workspaceClass, @"defaultWorkspace");
        if (!workspace) return result;

        NSArray *apps = DGCall0(workspace, @"allInstalledApplications");
        if (![apps isKindOfClass:NSArray.class] || apps.count == 0) {
            id fallback = DGCall1(workspace, @"applicationsOfType:", 0);
            if ([fallback isKindOfClass:NSArray.class]) apps = fallback;
        }
        if (![apps isKindOfClass:NSArray.class]) return result;

        for (id proxy in apps) {
            @try {
                NSString *bundleID = DGStringValue(proxy, @"bundleIdentifier");
                if (!bundleID.length || [bundleID isEqualToString:ownBundle]) {
                    continue;
                }
                NSString *type = DGStringValue(proxy, @"applicationType");
                if (type.length && ![type isEqualToString:@"User"] &&
                    ![type isEqualToString:@"Developer"]) {
                    continue;
                }
                NSString *name = DGStringValue(proxy, @"localizedName");
                if (!name.length) name = DGStringValue(proxy, @"name");
                if (!name.length) name = bundleID;
                NSString *shortVersion = DGStringValue(proxy, @"shortVersionString");
                NSString *bundleVersion = DGStringValue(proxy, @"bundleVersion");

                NSNumber *storeItemID = DGNumberValue(proxy, @"storeItemID");
                if (!storeItemID || storeItemID.longLongValue == 0) {
                    storeItemID = DGNumberValue(proxy, @"itemID");
                }
                long long trackID = storeItemID ? storeItemID.longLongValue : 0;

                NSString *bundlePath = nil;
                id urlValue = DGCall0(proxy, @"bundleURL");
                if ([urlValue isKindOfClass:NSURL.class]) {
                    bundlePath = ((NSURL *)urlValue).path;
                }
                if (!bundlePath.length) {
                    bundlePath = DGStringValue(proxy, @"bundleExecutable");
                }

                [result addObject:@{
                    @"bundleID": bundleID,
                    @"name": name,
                    @"version": shortVersion ?: @"",
                    @"build": bundleVersion ?: @"",
                    @"applicationType": @"",
                    @"trackID": @(trackID),
                    @"bundlePath": bundlePath ?: @"",
                }];
            } @catch (__unused NSException *exception) {
            }
        }
    } @catch (__unused NSException *exception) {
    }

    [result sortUsingComparator:^NSComparisonResult(
        NSDictionary *left, NSDictionary *right) {
        return [left[@"name"] localizedCaseInsensitiveCompare:right[@"name"]];
    }];
    return [result copy];
}

BOOL DGKernelIsReady(void) {
    return krw_is_ready() ? YES : NO;
}


static NSArray<NSDictionary *> *DGParseSpringBoardAppLists(
    NSString *bundleList, NSString *nameList, NSString *versionList,
    NSString *trackList, NSString **errorMessage) {
    if (!bundleList.length || nameList == nil || versionList == nil ||
        trackList == nil) {
        if (errorMessage) *errorMessage = @"SpringBoard 没有返回应用列表文件";
        return nil;
    }
    NSString *listSeparator = [NSString stringWithFormat:@"%C", (unichar)0x1F];
    NSArray<NSString *> *bundleIDs = [bundleList componentsSeparatedByString:listSeparator];
    NSArray<NSString *> *names = [nameList componentsSeparatedByString:listSeparator];
    NSArray<NSString *> *versions = [versionList componentsSeparatedByString:listSeparator];
    NSArray<NSString *> *tracks = [trackList componentsSeparatedByString:listSeparator];
    if (bundleIDs.count == 1 && bundleIDs[0].length == 0) {
        if (errorMessage) *errorMessage = @"SpringBoard 没有返回任何应用";
        return nil;
    }
    if (bundleIDs.count != names.count ||
        bundleIDs.count != versions.count ||
        bundleIDs.count != tracks.count) {
        if (errorMessage) *errorMessage = @"SpringBoard 应用表字段数量不一致";
        return nil;
    }

    NSMutableArray<NSDictionary *> *apps = [NSMutableArray array];
    for (NSUInteger i = 0; i < bundleIDs.count; ++i) {
        NSString *bundleID = bundleIDs[i];
        if (!bundleID.length || [bundleID isEqualToString:@"<null>"]) continue;
        NSString *name = names[i];
        if (!name.length || [name isEqualToString:@"<null>"]) name = bundleID;
        NSString *version = versions[i];
        if ([version isEqualToString:@"<null>"]) version = @"";
        NSString *trackString = tracks[i];
        long long trackID = 0;
        if (trackString.length && ![trackString isEqualToString:@"<null>"] &&
            ![trackString isEqualToString:@"(null)"]) {
            trackID = trackString.longLongValue;
        }
        [apps addObject:@{
            @"bundleID": bundleID,
            @"name": name,
            @"version": version,
            @"build": @"",
            @"applicationType": @"",
            @"trackID": @(trackID),
            @"bundlePath": @"",
        }];
    }
    [apps sortUsingComparator:^NSComparisonResult(
        NSDictionary *left, NSDictionary *right) {
        return [left[@"name"] localizedCaseInsensitiveCompare:right[@"name"]];
    }];
    if (errorMessage) *errorMessage = nil;
    return [apps copy];
}

static NSArray<NSDictionary *> *DGParseSpringBoardAppCombined(
    NSString *combined, NSString **errorMessage) {
    if (!combined.length) {
        if (errorMessage) *errorMessage = @"SpringBoard 返回空应用表";
        return nil;
    }
    NSString *fieldSeparator = [NSString stringWithFormat:@"%C", (unichar)0x1E];
    NSString *listSeparator = [NSString stringWithFormat:@"%C", (unichar)0x1F];
    NSArray<NSString *> *fields = [combined componentsSeparatedByString:fieldSeparator];
    if (fields.count < 5 || ![fields[0] isEqualToString:@"APPDG1"]) {
        if (errorMessage) *errorMessage = @"SpringBoard 应用表格式异常（缺少 APPDG1 标记）";
        return nil;
    }
    return DGParseSpringBoardAppLists(fields[1], fields[2], fields[3],
                                      fields[4], errorMessage);
}

void DGInstalledAppsFromSpringBoard(void (^log)(NSString *),
                                    void (^done)(NSArray *apps, NSString *error)) {
    void (^logger)(NSString *) = log ? [log copy] : nil;
    void (^finish)(NSArray *, NSString *) = done ? [done copy] : nil;
    dispatch_async(DGCtrlQueue(), ^{
        NSError *error = nil;
        BOOL passed = DGEnsureKernel(logger, &error);
        NSArray<NSDictionary *> *apps = nil;
        NSString *message = nil;
        if (passed) {
            NSString *documents = NSSearchPathForDirectoriesInDomains(
                NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
            NSString *basePath = [documents stringByAppendingPathComponent:
                @"springboard_apps"];
            NSArray<NSString *> *suffixes = @[@".bundle", @".name", @".version", @".track"];
            for (NSString *suffix in suffixes) {
                [[NSFileManager defaultManager] removeItemAtPath:
                    [basePath stringByAppendingString:suffix] error:nil];
            }
            if (logger) logger(@"Reading LSApplicationWorkspace via SpringBoard…");
            passed = DGWorkerOperation(logger,
                ^BOOL(NSError **operationError) {
                    return krw_duo_fetch_app_list(basePath.UTF8String, logger,
                                                  operationError);
                }, &error);
            if (passed) {
                NSString *bundles = [NSString stringWithContentsOfFile:
                    [basePath stringByAppendingString:@".bundle"]
                    encoding:NSUTF8StringEncoding error:nil];
                NSString *names = [NSString stringWithContentsOfFile:
                    [basePath stringByAppendingString:@".name"]
                    encoding:NSUTF8StringEncoding error:nil];
                NSString *versions = [NSString stringWithContentsOfFile:
                    [basePath stringByAppendingString:@".version"]
                    encoding:NSUTF8StringEncoding error:nil];
                NSString *tracks = [NSString stringWithContentsOfFile:
                    [basePath stringByAppendingString:@".track"]
                    encoding:NSUTF8StringEncoding error:nil];
                NSString *parseError = nil;
                if (bundles.length && names.length && versions.length &&
                    tracks.length) {
                    apps = DGParseSpringBoardAppLists(bundles, names, versions,
                                                      tracks, &parseError);
                } else {
                    if (logger) logger(@"Files unavailable; trying general pasteboard…");
                    __block NSString *pasteboardString = nil;
                    dispatch_sync(dispatch_get_main_queue(), ^{
                        pasteboardString =
                            UIPasteboard.generalPasteboard.string;
                    });
                    apps = DGParseSpringBoardAppCombined(pasteboardString,
                                                         &parseError);
                }
                if (!apps) {
                    message = parseError ?: @"SpringBoard 应用表解析失败";
                    passed = NO;
                }
            }
        }
        if (!passed && !message) {
            message = error.localizedDescription ?: @"读取 SpringBoard 应用列表失败";
        }
        if (finish) finish(apps, passed ? nil : message);
    });
}

static id DGCall1Object(id object, NSString *selectorName, id argument) {
    if (!object || !selectorName.length) return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (!selector || ![object respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL, id))objc_msgSend)(object, selector, argument);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static void DGLoadApplicationWorkspaceFrameworks(void) {
    dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices",
           RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices",
           RTLD_NOW);
    dlopen("/System/Library/PrivateFrameworks/MobileSystemServices.framework/MobileSystemServices",
           RTLD_NOW);
}

static id DGCall2(id object, NSString *selectorName, uintptr_t a1, uintptr_t a2) {
    if (!object || !selectorName.length) return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (!selector || ![object respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL, uintptr_t, uintptr_t))objc_msgSend)(
            object, selector, a1, a2);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

NSString *DGProxyProbe2(NSString *bundleID) {
    if (!bundleID.length) return @"empty";
    @try {
        DGLoadApplicationWorkspaceFrameworks();
        Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
        id workspace = workspaceClass ?
            DGCall0((id)workspaceClass, @"defaultWorkspace") : nil;
        NSMutableString *out = [NSMutableString string];
        [out appendFormat:@"ws=%@ ", workspace ? @"ok" : @"nil"];
        if (!workspace) return out;
        id apps = DGCall0(workspace, @"allInstalledApplications");
        [out appendFormat:@"apps=%@ ",
            [apps isKindOfClass:NSArray.class] ?
                [NSString stringWithFormat:@"%lu", (unsigned long)[apps count]] :
                @"nil"];
        id proxy = DGCall1Object(workspace,
            @"applicationProxyForIdentifier:", bundleID);
        [out appendFormat:@"wsProxy=%@ ", proxy ? @"yes" : @"nil"];
        if (!proxy) {
            Class proxyClass = NSClassFromString(@"LSApplicationProxy");
            proxy = proxyClass ? DGCall1Object((id)proxyClass,
                @"applicationProxyForIdentifier:", bundleID) : nil;
            [out appendFormat:@"clsProxy=%@ ", proxy ? @"yes" : @"nil"];
        }
        if (proxy) {
            id bid = DGCall0(proxy, @"bundleIdentifier");
            [out appendFormat:@"bid=%@ ", bid ?: @"nil"];
            id item = DGCall0(proxy, @"itemID");
            [out appendFormat:@"itemID=%@ ", item ?: @"nil"];
            NSData *icon = DGCall2(proxy,
                @"iconDataForVariant:withOptions:", 34, 0);
            [out appendFormat:@"icon=%@ ", icon ?
                [NSString stringWithFormat:@"%lu",
                    (unsigned long)icon.length] : @"nil"];
        }
        return out;
    } @catch (NSException *exception) {
        return [NSString stringWithFormat:@"EXC %@", exception.reason];
    }
}

NSString *DGProxyProbe(NSString *bundleID) {
    if (!bundleID.length) return @"empty";
    @try {
        DGLoadApplicationWorkspaceFrameworks();
        Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
        id workspace = workspaceClass ?
            DGCall0((id)workspaceClass, @"defaultWorkspace") : nil;
        NSMutableString *out = [NSMutableString string];
        [out appendFormat:@"ws=%@ ", workspace ?
            NSStringFromClass([workspace class]) : @"nil"];
        id proxy = workspace ? DGCall1Object(workspace,
            @"applicationProxyForIdentifier:", bundleID) : nil;
        if (!proxy) {
            Class proxyClass = NSClassFromString(@"LSApplicationProxy");
            if (proxyClass) {
                proxy = DGCall1Object((id)proxyClass,
                    @"applicationProxyForIdentifier:", bundleID);
            }
            [out appendString:@"viaClass "];
        }
        [out appendFormat:@"proxy=%@ ", proxy ?
            NSStringFromClass([proxy class]) : @"nil"];
        if (proxy) {
            NSArray<NSString *> *keys = @[@"storeItemID", @"itemID",
                @"storeItemIdentifier", @"applicationType",
                @"shortVersionString", @"localizedName", @"bundleVersion"];
            for (NSString *key in keys) {
                @try {
                    id value = [proxy valueForKey:key];
                    [out appendFormat:@"%@=%@ ", key, value ?: @"(nil)"];
                } @catch (__unused NSException *exception) {
                    [out appendFormat:@"%@=EXC ", key];
                }
            }
        }
        return out;
    } @catch (NSException *exception) {
        return [NSString stringWithFormat:@"EXC %@", exception.reason];
    }
}

long long DGStoreItemID(NSString *bundleID) {
    if (!bundleID.length) return 0;
    @try {
        DGLoadApplicationWorkspaceFrameworks();
        Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
        id workspace = workspaceClass ?
            DGCall0((id)workspaceClass, @"defaultWorkspace") : nil;
        id proxy = nil;
        if (workspace) {
            proxy = DGCall1Object(workspace,
                @"applicationProxyForIdentifier:", bundleID);
        }
        if (!proxy) {
            Class proxyClass = NSClassFromString(@"LSApplicationProxy");
            if (proxyClass) {
                proxy = DGCall1Object((id)proxyClass,
                    @"applicationProxyForIdentifier:", bundleID);
            }
        }
        if (!proxy) return 0;
        NSNumber *itemID = DGNumberValue(proxy, @"storeItemID");
        if (!itemID || itemID.longLongValue == 0) {
            itemID = DGNumberValue(proxy, @"itemID");
        }
        return itemID ? itemID.longLongValue : 0;
    } @catch (__unused NSException *exception) {
        return 0;
    }
}

static NSDictionary *DGLocalInstallProgress(NSString *bundleID) {
    if (!bundleID.length) {
        return @{@"available": @NO, @"source": @"local",
                 @"reason": @"empty bundle id"};
    }
    @try {
        DGLoadApplicationWorkspaceFrameworks();
        Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
        id workspace = DGCall0((id)workspaceClass, @"defaultWorkspace");
        id proxy = nil;
        if (workspace) {
            proxy = DGCall1Object(workspace,
                @"applicationProxyForIdentifier:", bundleID);
        }
        if (!proxy) {
            Class proxyClass = NSClassFromString(@"LSApplicationProxy");
            if (proxyClass) {
                proxy = DGCall1Object((id)proxyClass,
                    @"applicationProxyForIdentifier:", bundleID);
            }
        }
        if (!proxy) {
            return @{@"available": @NO, @"source": @"local",
                     @"reason": @"LSApplicationProxy unavailable"};
        }
        SEL progressSelector = NSSelectorFromString(@"installProgress");
        if (!progressSelector || ![proxy respondsToSelector:progressSelector]) {
            return @{@"available": @NO, @"source": @"local",
                     @"reason": @"installProgress selector unavailable"};
        }
        NSMutableDictionary *result = [@{
            @"available": @YES,
            @"source": @"local",
            @"installing": @NO,
            @"indeterminate": @NO,
        } mutableCopy];
        NSString *version = DGStringValue(proxy, @"shortVersionString");
        if (version.length) result[@"version"] = version;
        id placeholder = DGCall0(proxy, @"isPlaceholder");
        if ([placeholder isKindOfClass:NSNumber.class]) {
            result[@"placeholder"] = placeholder;
            if ([(NSNumber *)placeholder boolValue]) result[@"installing"] = @YES;
        }
        id value = DGCall0(proxy, @"installProgress");
        if ([value isKindOfClass:NSProgress.class]) {
            NSProgress *progress = (NSProgress *)value;
            result[@"installing"] = @YES;
            result[@"fraction"] = @(progress.fractionCompleted);
            result[@"completed"] = @(progress.completedUnitCount);
            result[@"total"] = @(progress.totalUnitCount);
            result[@"indeterminate"] = @(progress.isIndeterminate);
            result[@"paused"] = @(progress.isPaused);
            result[@"reason"] = @"NSProgress";
        } else {
            result[@"reason"] = @"no active NSProgress";
        }
        return result;
    } @catch (NSException *exception) {
        return @{@"available": @NO, @"source": @"local",
                 @"reason": exception.reason ?: @"local progress exception"};
    }
}

void DGQueryInstallProgress(NSString *bundleID, void (^done)(NSDictionary *)) {
    void (^finish)(NSDictionary *) = done ? [done copy] : nil;
    NSString *targetBundle = [bundleID copy];
    dispatch_async(DGCtrlQueue(), ^{
        // Local-only: never hijack SpringBoard just to poll progress (the
        // remote LSApplicationProxy installProgress is usually inactive anyway).
        NSDictionary *local = DGLocalInstallProgress(targetBundle);
        if (finish) {
            dispatch_async(dispatch_get_main_queue(), ^{ finish(local); });
        }
    });
}

static NSString *DGSysctlString(const char *name) {
    size_t size = 0;
    if (!name || sysctlbyname(name, NULL, &size, NULL, 0) != 0 || size == 0) {
        return nil;
    }
    char *buffer = calloc(1, size + 1);
    if (!buffer) return nil;
    NSString *value = nil;
    if (sysctlbyname(name, buffer, &size, NULL, 0) == 0 && buffer[0]) {
        value = [NSString stringWithUTF8String:buffer];
    }
    free(buffer);
    return value;
}

void DGExportIcon(NSString *bundleID, void (^log)(NSString *),
                  void (^done)(BOOL, NSString *)) {
    void (^logger)(NSString *) = log ? [log copy] : nil;
    void (^finish)(BOOL, NSString *) = done ? [done copy] : nil;
    NSString *targetBundle = [bundleID copy];
    dispatch_async(DGCtrlQueue(), ^{
        NSError *error = nil;
        BOOL passed = NO;
        if (!targetBundle.length) {
            error = DGError(6, @"图标导出缺少 bundle ID");
        } else {
            NSString *documents = NSSearchPathForDirectoriesInDomains(
                NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
            NSString *iconsDir = [documents stringByAppendingPathComponent:
                @"icons"];
            [[NSFileManager defaultManager] createDirectoryAtPath:iconsDir
                withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *dest = [iconsDir stringByAppendingPathComponent:
                [targetBundle stringByAppendingPathExtension:@"png"]];
            [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
            passed = DGEnsureKernel(logger, &error);
            if (passed) {
                passed = DGWorkerOperation(logger,
                    ^BOOL(NSError **operationError) {
                        return krw_duo_export_icon(targetBundle.UTF8String,
                            dest.UTF8String, logger, operationError);
                    }, &error);
            }
        }
        NSString *message = passed ? @"图标已导出" :
            (error.localizedDescription ?: @"图标导出失败");
        if (logger) logger(message);
        if (finish) finish(passed, message);
    });
}

NSString *DGImportKernelcache(NSURL *sourceURL) {
    if (!sourceURL) return @"未选择文件";
    NSString *sourcePath = sourceURL.path;
    if (!sourcePath.length) return @"未选择文件";
    BOOL scoped = [sourceURL startAccessingSecurityScopedResource];
    NSString *errorMessage = nil;
    @try {
        NSFileManager *fm = NSFileManager.defaultManager;
        BOOL directory = NO;
        if (![fm fileExistsAtPath:sourcePath isDirectory:&directory] || directory) {
            errorMessage = @"所选文件不存在或不是文件";
        }
        if (!errorMessage) {
            NSString *machine = DGSysctlString("hw.model");
            NSString *build = DGSysctlString("kern.osversion");
            if (!machine.length || !build.length) {
                errorMessage = @"读取当前设备型号/系统 build 失败";
            } else {
                NSURL *caches = [[fm URLsForDirectory:NSCachesDirectory
                                             inDomains:NSUserDomainMask] firstObject];
                NSURL *directoryURL = [caches URLByAppendingPathComponent:@"Kernelcaches"
                                                               isDirectory:YES];
                NSError *error = nil;
                [fm createDirectoryAtURL:directoryURL
                    withIntermediateDirectories:YES attributes:nil error:&error];
                NSString *name = [NSString stringWithFormat:@"kernelcache.%@-%@.im4p",
                    machine, build];
                NSURL *destination = [directoryURL URLByAppendingPathComponent:name];
                if (!error) {
                    [fm removeItemAtURL:destination error:nil];
                    if (![fm copyItemAtPath:sourcePath toPath:destination.path
                                      error:&error]) {
                        errorMessage = error.localizedDescription ?:
                            @"复制 kernelcache 失败";
                    } else {
                        NSNumber *size = nil;
                        [destination getResourceValue:&size forKey:NSURLFileSizeKey
                                                error:nil];
                        if (size.unsignedLongLongValue < (1ULL << 20)) {
                            [fm removeItemAtURL:destination error:nil];
                            errorMessage = @"kernelcache 文件太小";
                        } else {
                            [destination setResourceValue:@YES
                                forKey:NSURLIsExcludedFromBackupKey error:nil];
                        }
                    }
                } else {
                    errorMessage = error.localizedDescription ?: @"创建缓存目录失败";
                }
            }
        }
    } @catch (NSException *exception) {
        errorMessage = exception.reason ?: @"导入 kernelcache 异常";
    }
    if (scoped) [sourceURL stopAccessingSecurityScopedResource];
    return errorMessage;
}

void DGInstallLocalIPA(NSString *ipaPath, NSString *bundleID,
                       void (^log)(NSString *), void (^done)(BOOL, NSString *)) {
    void (^logger)(NSString *) = log ? [log copy] : nil;
    void (^finish)(BOOL, NSString *) = done ? [done copy] : nil;
    NSString *path = [ipaPath copy];
    NSString *bundle = [bundleID copy];
    dispatch_async(DGCtrlQueue(), ^{
        NSError *error = nil;
        BOOL passed = DGEnsureKernel(logger, &error);
        if (passed) {
            if (logger) logger([NSString stringWithFormat:
                @"Installing local IPA via SpringBoard: bundle=%@", bundle]);
            passed = DGWorkerOperation(logger, ^BOOL(NSError **operationError) {
                return krw_duo_install_package(path.UTF8String,
                    bundle.UTF8String, logger, operationError);
            }, &error);
        }
        NSString *message = passed ?
            @"本地 IPA 安装已提交。" :
            (error.localizedDescription ?: @"本地 IPA 安装失败");
        if (logger) logger(message);
        if (finish) finish(passed, message);
    });
}
