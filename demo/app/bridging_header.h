#import <Foundation/Foundation.h>

// UI phases reported to SwiftUI. Keep in sync with content_view.swift.
typedef NS_ENUM(NSInteger, DemoPhase) {
    DemoPhaseIdle = 0,
    DemoPhaseKASLR = 1,
    DemoPhaseExploit = 2,
    DemoPhaseFind = 3,
    DemoPhaseRemoteCall = 4,   // remotecall'ing... (1/3)
    DemoPhaseDone = 5,
    DemoPhaseFailed = 6,
    DemoPhaseRemoteCall2 = 7,  // remotecall'ing... (2/3)
    DemoPhaseRemoteCall3 = 8,  // remotecall'ing... (3/3)
};

/// Runs KASLR + the kernel exploit (via the KRW engine) and then the RemoteCall
/// overlay demo.  Executes on a background queue; the block is called on that
/// queue and must hop to the main queue itself.
void RemoteCallRun(void (^phase)(DemoPhase phase));

/// Initializes KRW, proves the live RemoteCall layout, verifies that runtime
/// reads use the socket carrier, then restores all KRW-owned kernel state.
void KRWSelfTestRun(void (^completion)(BOOL passed));

/// Runs one SpringBoard getpid RemoteCall without creating the overlay. The
/// test restores the target and KRW state before reporting completion.
void RCGetPIDSelfTestRun(void (^completion)(BOOL passed));

// Standalone downgrade app bridge (demo_run.m).
FOUNDATION_EXPORT NSArray<NSDictionary *> * _Nullable DGInstalledApps(void);
FOUNDATION_EXPORT void DGKernelInit(void (^ _Nullable log)(NSString * _Nullable),
                                    void (^ _Nullable done)(BOOL, NSString * _Nullable));
FOUNDATION_EXPORT void DGKernelDeinit(void (^ _Nullable done)(BOOL, NSString * _Nullable));
FOUNDATION_EXPORT void DGTestRemoteCall(void (^ _Nullable log)(NSString * _Nullable),
                                        void (^ _Nullable done)(BOOL, NSString * _Nullable));
FOUNDATION_EXPORT void DGStartDowngrade(int64_t trackId, int64_t versionId,
                                        NSString * _Nullable bundleID,
                                        BOOL installed,
                                        void (^ _Nullable log)(NSString * _Nullable),
                                        void (^ _Nullable done)(BOOL, NSString * _Nullable));
FOUNDATION_EXPORT BOOL DGKernelIsReady(void);
FOUNDATION_EXPORT BOOL DGWorkerOperationActive(void);
FOUNDATION_EXPORT BOOL DGWorkerOperationQuarantined(void);
FOUNDATION_EXPORT long long DGStoreItemID(NSString * _Nullable bundleID);
FOUNDATION_EXPORT NSString * _Nullable DGProxyProbe(NSString * _Nullable bundleID);
FOUNDATION_EXPORT NSString * _Nullable DGProxyProbe2(NSString * _Nullable bundleID);
FOUNDATION_EXPORT void DGInstalledAppsFromSpringBoard(
    void (^ _Nullable log)(NSString * _Nullable),
    void (^ _Nullable done)(NSArray * _Nullable apps, NSString * _Nullable error));
FOUNDATION_EXPORT void DGQueryInstallProgress(
    NSString * _Nullable bundleID,
    void (^ _Nullable done)(NSDictionary * _Nullable progress));
FOUNDATION_EXPORT void DGInstallLocalIPA(
    NSString * _Nullable ipaPath,
    NSString * _Nullable bundleID,
    void (^ _Nullable log)(NSString * _Nullable),
    void (^ _Nullable done)(BOOL, NSString * _Nullable));
FOUNDATION_EXPORT NSString * _Nullable DGImportKernelcache(NSURL * _Nullable sourceURL);
FOUNDATION_EXPORT void DGExportIcon(NSString * _Nullable bundleID,
    void (^ _Nullable log)(NSString * _Nullable),
    void (^ _Nullable done)(BOOL, NSString * _Nullable));
