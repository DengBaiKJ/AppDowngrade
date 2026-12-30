#import "krw_util.h"

#import <string.h>
#import <sys/sysctl.h>
#import <dispatch/dispatch.h>

BOOL KRWIsCanonicalKernelAddress(uint64_t address) {
    // Kernel logical tags occupy bits 59:56. Normalize only those four bits
    // for validation. The carrier still receives the original tagged address.
    uint64_t normalized = address | 0x0f00000000000000ULL;
    return (normalized & 0xffff800000000000ULL) ==
        0xffff800000000000ULL;
}

BOOL KRWKernelPointersCarryMTETags(void) {
    // Hardware MTE (FEAT_MTE) tells us whether the kalloc tag in bits 59:56
    // is a real memory tag the CPU validates on access. On HW-MTE parts
    // (A19 Pro and up) the tag must be preserved: stripping it before a
    // tagged access can raise a tag-check fault. On parts without hardware
    // MTE the same nibble is only a software allocator tag; the CPU does not
    // validate it, but a tagged kernel VA fails the kernel's access_ok()
    // when the socket carrier hands it to copyin/copyout as a user-buffer
    // address (EFAULT), so it must be normalized.  Approach from Facet's
    // FacetHasHardwareMTE() in Sources/Core/FacetKRWFile.m.
    static int cached = -1;
    if (cached < 0) {
        int value = 0;
        size_t size = sizeof(value);
        if (sysctlbyname("hw.optional.arm.FEAT_MTE", &value,
                         &size, NULL, 0) == 0) {
            cached = value ? 1 : 0;
        } else {
            cached = 0;
        }
    }
    return cached == 1;
}

NSString *KRWHex64(uint64_t value) {
    return [NSString stringWithFormat:@"0x%016llx", value];
}

uint32_t KRWRead32(NSData *data, NSUInteger offset) {
    if (offset > data.length || sizeof(uint32_t) > data.length - offset) {
        return 0;
    }
    uint32_t value = 0;
    memcpy(&value, (const uint8_t *)data.bytes + offset, sizeof(value));
    return value;
}

uint64_t KRWRead64(NSData *data, NSUInteger offset) {
    if (offset > data.length || sizeof(uint64_t) > data.length - offset) {
        return 0;
    }
    uint64_t value = 0;
    memcpy(&value, (const uint8_t *)data.bytes + offset, sizeof(value));
    return value;
}

BOOL KRWWrite32(NSMutableData *data, NSUInteger offset, uint32_t value) {
    if (offset > data.length || sizeof(value) > data.length - offset) return NO;
    memcpy((uint8_t *)data.mutableBytes + offset, &value, sizeof(value));
    return YES;
}

BOOL KRWWrite64(NSMutableData *data, NSUInteger offset, uint64_t value) {
    if (offset > data.length || sizeof(value) > data.length - offset) return NO;
    memcpy((uint8_t *)data.mutableBytes + offset, &value, sizeof(value));
    return YES;
}
