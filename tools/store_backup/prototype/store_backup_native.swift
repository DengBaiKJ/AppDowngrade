import Foundation

extension AppStoreBackupClient {
    static let shared = AppStoreBackupClient(transport: AppStoreBackupTransport(send: { request in
        await withCheckedContinuation { continuation in
            DGBackupStoreRequestJSON(request) { response in
                continuation.resume(returning: response)
            }
        }
    }, cancel: { operationID in
        DGBackupStoreCancel(operationID)
    }))
}
