#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs the independent App Store client on its own serial queue.
FOUNDATION_EXPORT void DGBackupStoreRequestJSON(NSString *request,
                                                void (^completion)(NSString *response));
FOUNDATION_EXPORT void DGBackupStoreCancel(NSString *operationID);

NS_ASSUME_NONNULL_END
