#import <Foundation/Foundation.h>

#import "krw.h"
#import "duo_worker_io.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT BOOL krw_duo_remotecall_milestone_is_supported(void);

// A failed worker request must not fall back to controller-local kernel I/O.
FOUNDATION_EXPORT BOOL krw_duo_attach_worker_io(
    RCDuoWorkerIO *io, NSError **error);
FOUNDATION_EXPORT void krw_duo_detach_worker_io(void);
FOUNDATION_EXPORT BOOL krw_duo_worker_io_quarantined(void);

FOUNDATION_EXPORT BOOL krw_duo_remote_call(
    void (^ _Nullable progress)(NSInteger stage),
    krw_log_block_t _Nullable logger,
    NSError **error);

// Runs only the cross-process getpid call and restores the target. It does
// not create the visual overlay. `remotePID` receives SpringBoard's PID.
FOUNDATION_EXPORT BOOL krw_duo_getpid(
    pid_t *remotePID,
    krw_log_block_t _Nullable logger,
    NSError **error);

// Submits an App Store re-download/purchase for a specific external version
// through StoreKitUI running inside SpringBoard. This is the same path as a
// normal App Store update, so the app bundle is replaced without uninstalling
// the application or deleting its data container.
FOUNDATION_EXPORT BOOL krw_duo_downgrade_app(
    int64_t adamId,
    int64_t versionId,
    krw_log_block_t _Nullable logger,
    NSError **error);

// Submits an App Store install (not update) for an app that is not currently
// installed, using the same StoreKitUI channel with installed=0 parameters.
FOUNDATION_EXPORT BOOL krw_duo_install_app(
    int64_t adamId,
    int64_t versionId,
    krw_log_block_t _Nullable logger,
    NSError **error);

// Installs a local, already SINF-patched IPA in SpringBoard with
// LSApplicationWorkspace. The path must be readable by SpringBoard (for
// example the AppDowngrade Documents directory).
FOUNDATION_EXPORT BOOL krw_duo_install_package(
    const char * _Nullable ipaPath,
    const char * _Nullable bundleID,
    krw_log_block_t _Nullable logger,
    NSError **error);

// Reads LSApplicationWorkspace in SpringBoard and publishes a compact
// unit-separated app table through the general pasteboard.
FOUNDATION_EXPORT BOOL krw_duo_fetch_app_list(
    const char * _Nullable destinationPath,
    krw_log_block_t _Nullable logger,
    NSError **error);

// Exports one installed app's home-screen icon as PNG via SpringBoard.
FOUNDATION_EXPORT BOOL krw_duo_export_icon(
    const char * _Nullable bundleID,
    const char * _Nullable destinationPath,
    krw_log_block_t _Nullable logger,
    NSError **error);

// Polls LSApplicationProxy.installProgress inside SpringBoard. `active` is YES
// while App Store is exposing an NSProgress object. The query does not submit
// or mutate a transaction.
FOUNDATION_EXPORT BOOL krw_duo_get_install_progress(
    const char * _Nullable bundleID,
    int64_t * _Nullable completed,
    int64_t * _Nullable total,
    BOOL * _Nullable active,
    krw_log_block_t _Nullable logger,
    NSError **error);

NS_ASSUME_NONNULL_END
