#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

BOOL KRWIsCanonicalKernelAddress(uint64_t address);
/// YES when the hardware implements MTE (hw.optional.arm.FEAT_MTE): the
/// 4-bit kalloc tag in bits 59:56 of 42-bit kernel pointers is validated by
/// the CPU and must be preserved for kernel reads. On parts without hardware
/// MTE the same nibble is only a software allocator tag and is stripped so
/// kernel access_ok() accepts the address (Facet's FacetHasHardwareMTE).
BOOL KRWKernelPointersCarryMTETags(void);
NSString *KRWHex64(uint64_t value);

uint32_t KRWRead32(NSData *data, NSUInteger offset);
uint64_t KRWRead64(NSData *data, NSUInteger offset);
BOOL KRWWrite32(NSMutableData *data, NSUInteger offset, uint32_t value);
BOOL KRWWrite64(NSMutableData *data, NSUInteger offset, uint64_t value);

NS_ASSUME_NONNULL_END
