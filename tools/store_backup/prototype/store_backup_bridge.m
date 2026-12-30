#import "store_backup_bridge.h"
#import <Security/Security.h>
#include <stdlib.h>
#include <string.h>

// The library contains only the independent account/download client.
extern char *DGStoreRequest(char *request);
extern void DGStoreFree(char *response);
extern void DGStoreCancel(char *operationID);

static void DGBackupErase(void *buffer, size_t count) {
    volatile unsigned char *bytes = buffer;
    while (count--) *bytes++ = 0;
}

void DGBackupStoreRequestJSON(NSString *request, void (^completion)(NSString *)) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("app.backup.account", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{
        @autoreleasepool {
            NSString *response = @"{\"ok\":false,\"code\":\"invalid_request\"}";
            NSData *input = [request dataUsingEncoding:NSUTF8StringEncoding];
            if (input.length > 0 && input.length <= 65536) {
                char *bytes = calloc(input.length + 1, 1);
                if (bytes) {
                    memcpy(bytes, input.bytes, input.length);
                    char *result = DGStoreRequest(bytes);
                    DGBackupErase(bytes, input.length + 1);
                    free(bytes);
                    if (result) {
                        size_t count = strnlen(result, 16385);
                        if (count <= 16384) {
                            response = [[NSString alloc] initWithBytes:result length:count
                                                             encoding:NSUTF8StringEncoding] ?: response;
                        }
                        DGStoreFree(result);
                    }
                }
            }
            completion(response);
        }
    });
}

void DGBackupStoreCancel(NSString *operationID) {
    DGStoreCancel((char *)operationID.UTF8String);
}

static NSMutableDictionary *DGBackupKeychainQuery(const char *key) {
    if (!key || strnlen(key, 65) > 64) return nil;
    NSString *account = [NSString stringWithUTF8String:key];
    if (!account.length) return nil;
    return [@{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService: @"com.dengbai.appstore.backup.accounts",
              (__bridge id)kSecAttrAccount: account,
              (__bridge id)kSecAttrSynchronizable: @NO} mutableCopy];
}

int DGStoreKeychainRead(const char *key, void **bytes, size_t *size) {
    @autoreleasepool {
        if (!bytes || !size) return errSecParam;
        *bytes = NULL;
        *size = 0;
        NSMutableDictionary *query = DGBackupKeychainQuery(key);
        if (!query) return errSecParam;
        query[(__bridge id)kSecReturnData] = @YES;
        query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
        CFTypeRef raw = NULL;
        OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &raw);
        if (status != errSecSuccess) return (int)status;
        NSData *data = CFBridgingRelease(raw);
        if (![data isKindOfClass:NSData.class] || data.length == 0 || data.length > 4 * 1024 * 1024)
            return errSecDecode;
        void *copy = malloc(data.length);
        if (!copy) return errSecAllocate;
        memcpy(copy, data.bytes, data.length);
        *bytes = copy;
        *size = data.length;
        return errSecSuccess;
    }
}

int DGStoreKeychainWrite(const char *key, const void *bytes, size_t size) {
    @autoreleasepool {
        NSMutableDictionary *query = DGBackupKeychainQuery(key);
        if (!query || !bytes || !size || size > 4 * 1024 * 1024) return errSecParam;
        NSDictionary *update = @{(__bridge id)kSecValueData: [NSData dataWithBytes:bytes length:size],
                                (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly};
        OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)update);
        if (status == errSecItemNotFound) {
            [query addEntriesFromDictionary:update];
            status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
        }
        return (int)status;
    }
}

int DGStoreKeychainRemove(const char *key) {
    @autoreleasepool {
        NSMutableDictionary *query = DGBackupKeychainQuery(key);
        if (!query) return errSecParam;
        OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
        return status == errSecItemNotFound ? errSecSuccess : (int)status;
    }
}
