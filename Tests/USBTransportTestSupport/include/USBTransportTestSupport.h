#import <Foundation/Foundation.h>
#import "USBTransport.h"

NS_ASSUME_NONNULL_BEGIN

/// A fresh, single-use IOUSBLib interface per test, with scripted bulk reads.
@interface GUMockInterface : NSObject
@property(nonatomic) uint16_t vendor, product, packetSize;
@property(nonatomic) uint8_t configuration, number, alternate, classCode, subclassCode, protocolCode;
@property(nonatomic) uint8_t endpointCount, endpointNumber, transferType;
@property(nonatomic) BOOL reversed, duplicateDirection, failQuery, failOpen;
@property(nonatomic) NSUInteger failTransfer; // One-based; zero means no fault.
@property(nonatomic, copy) NSArray<NSData *> *responses;
@property(nonatomic, readonly) NSUInteger queries, pluginReleases, opens, closes, releases, unexpectedCalls;
@property(nonatomic, readonly) NSArray<NSString *> *transfers;
@property(nonatomic, readonly) NSArray<NSData *> *sent;
- (nullable GUUSBTransport *)makeTransportWithError:(NSError **)error NS_SWIFT_NAME(makeTransport());
@end

NS_ASSUME_NONNULL_END
