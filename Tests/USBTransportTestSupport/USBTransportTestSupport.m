#import "USBTransportTestSupport.h"
#import <IOKit/IOCFPlugIn.h>
#import <IOKit/usb/IOUSBLib.h>
#import <objc/runtime.h>

// Only the test target sees the initializer used after plug-in creation.
@interface GUUSBTransport (MockInterface)
- (nullable instancetype)initWithOwnedPlugin:(IOCFPlugInInterface **)plugin error:(NSError **)error;
@end

@interface GUMockInterface ()
@property(nonatomic, readwrite) NSUInteger queries, pluginReleases, opens, closes, releases, unexpectedCalls;
@property(nonatomic) NSUInteger responseIndex;
@property(nonatomic, readonly) NSMutableArray<NSString *> *log;
@property(nonatomic, readonly) NSMutableArray<NSData *> *packets;
@end

typedef struct {
    IOUSBInterfaceInterface942 *methods; // IOUSBLib passes the address of this first field.
    __unsafe_unretained GUMockInterface *owner;
} MockInterface;

typedef struct {
    IOCFPlugInInterface *methods;
    MockInterface *interface;
} MockPlugin;

static HRESULT query(void *p, CFUUIDBytes requested, LPVOID *result) {
    MockInterface *interface = ((MockPlugin *)p)->interface;
    GUMockInterface *m = interface->owner;
    m.queries++;
    CFUUIDBytes expected = CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID942);
    if (memcmp(&requested, &expected, sizeof(expected))) m.unexpectedCalls++;
    if (m.failQuery || m.unexpectedCalls) return E_NOINTERFACE;
    *result = &interface->methods;
    return S_OK;
}
static ULONG releasePlugin(void *p) {
    ((MockPlugin *)p)->interface->owner.pluginReleases++;
    return 0;
}
static IOCFPlugInInterface pluginMethods = { .QueryInterface = query, .Release = releasePlugin };

static GUMockInterface *mock(void *p) { return ((MockInterface *)p)->owner; }
static ULONG releaseInterface(void *p) { mock(p).releases++; return 0; }
static IOReturn openInterface(void *p) {
    if (mock(p).pluginReleases != 1) mock(p).unexpectedCalls++;
    mock(p).opens++;
    return mock(p).failOpen ? kIOReturnExclusiveAccess : kIOReturnSuccess;
}
static IOReturn closeInterface(void *p) { mock(p).closes++; return kIOReturnSuccess; }

#define GETTER(name, type) static IOReturn name(void *p, type *v) { *v = mock(p).name; return kIOReturnSuccess; }
GETTER(vendor, UInt16)
GETTER(product, UInt16)
GETTER(configuration, UInt8)
GETTER(number, UInt8)
GETTER(alternate, UInt8)
GETTER(classCode, UInt8)
GETTER(subclassCode, UInt8)
GETTER(protocolCode, UInt8)
GETTER(endpointCount, UInt8)
#undef GETTER

static IOReturn properties(void *p, UInt8 ref, UInt8 *direction, UInt8 *endpoint,
                           UInt8 *type, UInt16 *packet, UInt8 *interval) {
    if (ref != 1 && ref != 2) return kIOReturnBadArgument;
    GUMockInterface *m = mock(p);
    *direction = m.duplicateDirection || ref == (m.reversed ? 2 : 1) ? kUSBIn : kUSBOut;
    *endpoint = m.endpointNumber;
    *type = m.transferType;
    *packet = m.packetSize;
    *interval = 0;
    return kIOReturnSuccess;
}

static BOOL transfer(GUMockInterface *m, NSString *direction, UInt8 ref, UInt32 size,
                     UInt32 idle, UInt32 completion) {
    if (idle != 10000 || completion != 10000) m.unexpectedCalls++;
    [m.log addObject:[NSString stringWithFormat:@"%@ %u:%u", direction, ref, size]];
    return m.log.count != m.failTransfer;
}
static IOReturn readPipe(void *p, UInt8 ref, void *bytes, UInt32 *size, UInt32 idle, UInt32 completion) {
    GUMockInterface *m = mock(p);
    if (!transfer(m, @"IN", ref, *size, idle, completion)) return kIOReturnTimeout;
    if (m.responseIndex >= m.responses.count) return kIOReturnUnderrun;
    NSData *packet = m.responses[m.responseIndex++];
    if (packet.length > *size) return kIOReturnOverrun;
    [packet getBytes:bytes length:packet.length];
    *size = (UInt32)packet.length;
    return kIOReturnSuccess;
}
static IOReturn writePipe(void *p, UInt8 ref, void *bytes, UInt32 size, UInt32 idle, UInt32 completion) {
    [mock(p).packets addObject:[NSData dataWithBytes:bytes length:size]];
    return transfer(mock(p), @"OUT", ref, size, idle, completion) ? kIOReturnSuccess : kIOReturnTimeout;
}
static IOReturn forbidden(void *p, UInt8 ref) { mock(p).unexpectedCalls++; return kIOReturnUnsupported; }
static IOReturn control(void *p, UInt8 ref, IOUSBDevRequest *req) { return forbidden(p, ref); }
static IOReturn controlTO(void *p, UInt8 ref, IOUSBDevRequestTO *req) { return forbidden(p, ref); }

static IOUSBInterfaceInterface942 methods = {
    .Release = releaseInterface, .USBInterfaceOpen = openInterface, .USBInterfaceClose = closeInterface,
    .GetDeviceVendor = vendor, .GetDeviceProduct = product, .GetConfigurationValue = configuration,
    .GetInterfaceNumber = number, .GetAlternateSetting = alternate, .GetInterfaceClass = classCode,
    .GetInterfaceSubClass = subclassCode, .GetInterfaceProtocol = protocolCode,
    .GetNumEndpoints = endpointCount, .GetPipeProperties = properties,
    .ReadPipeTO = readPipe, .WritePipeTO = writePipe, .ControlRequest = control, .ControlRequestTO = controlTO,
    .ResetPipe = forbidden, .ClearPipeStall = forbidden, .ClearPipeStallBothEnds = forbidden,
};

@implementation GUMockInterface {
    MockInterface _interface;
}
- (instancetype)init {
    if ((self = [super init])) {
        _vendor = 0x33fa; _product = 0xff02;
        _configuration = 1; _number = 3;
        _classCode = 8; _subclassCode = 6; _protocolCode = 0x50;
        _endpointCount = 2; _endpointNumber = 2; _transferType = kUSBBulk; _packetSize = 64;
        _responses = @[];
        _log = [NSMutableArray array];
        _packets = [NSMutableArray array];
    }
    return self;
}
- (NSArray<NSString *> *)transfers { return _log; }
- (NSArray<NSData *> *)sent { return _packets; }
- (GUUSBTransport *)makeTransportWithError:(NSError **)error {
    _interface = (MockInterface){ &methods, self };
    MockPlugin plugin = { &pluginMethods, &_interface };
    GUUSBTransport *transport = [[GUUSBTransport alloc] initWithOwnedPlugin:&plugin.methods error:error];
    // Keep the vtable context alive through the transport's dealloc, even when a test throws.
    if (transport) objc_setAssociatedObject(transport, &methods, self, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return transport;
}
@end
