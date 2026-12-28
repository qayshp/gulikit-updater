#import "USBTransport.h"
#import <IOKit/IOKitLib.h>
#import <IOKit/IOCFPlugIn.h>
#import <IOKit/usb/IOUSBLib.h>
#import <os/log.h>
#import <objc/runtime.h>

static void GUTrace(NSString *message) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("net.qays.ControllerFirmwareUtility", "usb-inspection"); });
    os_log_with_type(log, OS_LOG_TYPE_DEFAULT, "%{public}s", message.UTF8String);
}

// The sentinel retains labels only, never the framework object it observes.
@interface GULifetimeTrace : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *kind;
@property(nonatomic) uint64_t registryID;
@end
@implementation GULifetimeTrace
- (void)dealloc {
    GUTrace([NSString stringWithFormat:@"USB wrapper released kind=%@ trace=%@ registry=%llu",
        _kind, _identifier, (unsigned long long)_registryID]);
}
@end

static char GULifetimeTraceKey;
static NSString *GUTraceLifetime(NSObject *object, NSString *kind, io_service_t service) {
    @synchronized (object) {
        GULifetimeTrace *trace = objc_getAssociatedObject(object, &GULifetimeTraceKey);
        if (!trace) {
            trace = [GULifetimeTrace new];
            trace.identifier = NSUUID.UUID.UUIDString;
            trace.kind = [kind copy];
            uint64_t entryID = 0;
            IORegistryEntryGetRegistryEntryID(service, &entryID);
            trace.registryID = entryID;
            objc_setAssociatedObject(object, &GULifetimeTraceKey, trace, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            GUTrace([NSString stringWithFormat:@"USB wrapper observed kind=%@ class=%@ trace=%@ registry=%llu",
                kind, NSStringFromClass(object.class), trace.identifier, (unsigned long long)entryID]);
        }
        return trace.identifier;
    }
}

static BOOL GUFail(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"GuliKitUSB" code:1
        userInfo:@{NSLocalizedDescriptionKey: message}];
    return NO;
}
static void putLE32(uint8_t *p, uint32_t x) {
    for (int i = 0; i < 4; i++) p[i] = (uint8_t)(x >> (8 * i));
}

static const UInt32 GUTimeoutMS = 10000;
typedef IOUSBInterfaceInterface942 **GUInterface;

static BOOL GUInterfaceError(NSError **error, NSString *operation, IOReturn result) {
    return GUFail(error, [NSString stringWithFormat:@"IOUSBLib %@ failed (0x%08x): %s",
        operation, (uint32_t)result, mach_error_string(result)]);
}

static IOCFPlugInInterface **GUCopyPlugin(io_service_t service, NSError **error) {
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    IOReturn kr = IOCreatePlugInInterfaceForService(service, kIOUSBInterfaceUserClientTypeID,
        kIOCFPlugInInterfaceID, &plugin, &score);
    if (kr != kIOReturnSuccess || !plugin) {
        if (plugin) (*plugin)->Release(plugin);
        GUInterfaceError(error, @"IOCreatePlugInInterfaceForService", kr ?: kIOReturnNotFound);
        return NULL;
    }
    return plugin;
}

static NSSet<NSNumber *> *GUInterfaceIDs(io_service_t device, NSError **error) {
    io_iterator_t children = IO_OBJECT_NULL;
    if (IORegistryEntryGetChildIterator(device, kIOServicePlane, &children) != KERN_SUCCESS) {
        GUFail(error, @"Cannot snapshot USB interfaces before configuration"); return nil;
    }
    NSMutableSet<NSNumber *> *ids = [NSMutableSet set];
    io_service_t service;
    while ((service = IOIteratorNext(children))) {
        uint64_t entryID = 0;
        if (IOObjectConformsTo(service, "IOUSBHostInterface")
            && IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS) {
            [ids addObject:@(entryID)];
        }
        IOObjectRelease(service);
    }
    IOObjectRelease(children);
    return ids;
}

// A claim is the only root of discovery. Never search by VID/PID, reopen the
// device, seize an interface or fall back to a different transport.
static IOCFPlugInInterface **GUCopyClaimedPlugin(IOUSBHostDevice *device, NSError **error) {
    NSSet<NSNumber *> *oldInterfaces = GUInterfaceIDs(device.ioService, error);
    if (!oldInterfaces) return NULL;
    NSTimeInterval started = NSProcessInfo.processInfo.systemUptime;
    // AccessoryAccess grants exclusive ownership. Record public-method dispatch
    // for diagnosis, but do not choose behavior using a private wrapper class.
    // Keep the established matching-suppression policy when configuration is
    // needed; the alternate overload did not resolve the observed NotReady.
    SEL standardSelector = @selector(configureWithValue:error:);
    SEL matchingSelector = @selector(configureWithValue:matchInterfaces:error:);
    BOOL overridesStandard = class_getMethodImplementation(device.class, standardSelector)
        != class_getMethodImplementation(IOUSBHostDevice.class, standardSelector);
    BOOL overridesMatching = class_getMethodImplementation(device.class, matchingSelector)
        != class_getMethodImplementation(IOUSBHostDevice.class, matchingSelector);
    GUTrace([NSString stringWithFormat:@"USB configuration dispatch overrides standard=%@ matching-control=%@",
        overridesStandard ? @"YES" : @"NO", overridesMatching ? @"YES" : @"NO"]);
    const IOUSBConfigurationDescriptor *currentConfiguration = device.configurationDescriptor;
    BOOL needsConfiguration = !currentConfiguration || currentConfiguration->bConfigurationValue != 1;
    if (needsConfiguration && ![device configureWithValue:1 matchInterfaces:NO error:error]) return NULL;
    GUTrace(needsConfiguration ? @"USB configuration 1 selected with matching suppressed"
        : @"USB configuration 1 already selected; redundant SET_CONFIGURATION skipped");
    // Wait for publication only. After selection even a failed plug-in
    // creation is terminal, including when the caller omitted NSError.
    for (int attempt = 0; attempt < 100; attempt++) {
        io_iterator_t children = IO_OBJECT_NULL;
        IOReturn kr = IORegistryEntryGetChildIterator(device.ioService, kIOServicePlane, &children);
        if (kr != kIOReturnSuccess) {
            GUInterfaceError(error, @"enumerating claimed interfaces", kr);
            return NULL;
        }
        io_service_t service;
        while ((service = IOIteratorNext(children))) {
            if (IOObjectConformsTo(service, "IOUSBHostInterface")) {
                id number = CFBridgingRelease(IORegistryEntryCreateCFProperty(service,
                    CFSTR("bInterfaceNumber"), kCFAllocatorDefault, 0));
                if ([number isKindOfClass:NSNumber.class] && [number isEqual:@3]) {
                    IOObjectRelease(children);
                    uint64_t entryID = 0;
                    kr = IORegistryEntryGetRegistryEntryID(service, &entryID);
                    if (kr != kIOReturnSuccess) {
                        IOObjectRelease(service);
                        GUInterfaceError(error, @"identifying interface 3", kr);
                        return NULL;
                    }
                    GUTrace([NSString stringWithFormat:
                        @"IOUSBLib interface 3 registry=%llu selected in %.1f ms (pre-config interfaces=%lu retained ID=%@)",
                        (unsigned long long)entryID, (NSProcessInfo.processInfo.systemUptime - started) * 1000,
                        oldInterfaces.count, [oldInterfaces containsObject:@(entryID)] ? @"YES" : @"NO"]);
                    IOCFPlugInInterface **plugin = GUCopyPlugin(service, error);
                    IOObjectRelease(service);
                    return plugin;
                }
            }
            IOObjectRelease(service);
        }
        IOObjectRelease(children);
        [NSThread sleepForTimeInterval:0.02];
    }
    GUFail(error, @"NS58 USB interface 3 did not appear within 2 seconds");
    return NULL;
}

@implementation GUUSBTransport {
    GUInterface _interface;
    BOOL _opened;
    UInt8 _inputRef;
    UInt8 _outputRef;
    uint32_t _tag;
}
+ (NSString *)traceDeviceLifetime:(IOUSBHostDevice *)device {
    return GUTraceLifetime(device, @"device", device.ioService);
}
- (instancetype)initWithDevice:(IOUSBHostDevice *)device error:(NSError **)error {
    IOCFPlugInInterface **plugin = GUCopyClaimedPlugin(device, error);
    if (!plugin) return nil;
    return [self initWithOwnedPlugin:plugin error:error];
}

// Tests substitute the plug-in here, not a second device discovery path.
// Release the intermediate reference after QueryInterface; do not Stop it.
- (instancetype)initWithOwnedPlugin:(IOCFPlugInInterface **)plugin error:(NSError **)error {
    self = [super init];
    if (!self) { (*plugin)->Release(plugin); return nil; }
    // The unversioned UUID does not guarantee the timed pipe API.
    HRESULT hr = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID942),
        (LPVOID *)&_interface);
    (*plugin)->Release(plugin);
    if (hr != S_OK || !_interface) {
        GUFail(error, [NSString stringWithFormat:@"IOUSBLib QueryInterface(942) failed (HRESULT 0x%08x)",
            (uint32_t)hr]);
        [self close]; return nil;
    }
    IOReturn kr = (*_interface)->USBInterfaceOpen(_interface);
    if (kr != kIOReturnSuccess) {
        GUInterfaceError(error, @"USBInterfaceOpen", kr);
        [self close]; return nil;
    }
    _opened = YES;
    if (![self validateInterface:error]) { [self close]; return nil; }
    GUTrace([NSString stringWithFormat:
        @"IOUSBLib 942 open: NS58 IN=0x82 pipe=%u OUT=0x02 pipe=%u; inspection only",
        _inputRef, _outputRef]);
    return self;
}

- (BOOL)validateInterface:(NSError **)error {
    IOUSBInterfaceInterface942 *api = *_interface;
    UInt16 vendor = 0, product = 0;
    IOReturn kr = api->GetDeviceVendor(_interface, &vendor);
    if (kr != kIOReturnSuccess) return GUInterfaceError(error, @"GetDeviceVendor", kr);
    kr = api->GetDeviceProduct(_interface, &product);
    if (kr != kIOReturnSuccess) return GUInterfaceError(error, @"GetDeviceProduct", kr);
    if (vendor != 0x33fa || product != 0xff02)
        return GUFail(error, @"IOUSBLib device differs from the claimed updater profile");

    const struct {
        NSString *name;
        IOReturn (*get)(void *, UInt8 *);
        UInt8 expected;
    } fields[] = {
        {@"configuration", api->GetConfigurationValue, 1},
        {@"interface number", api->GetInterfaceNumber, 3},
        {@"alternate setting", api->GetAlternateSetting, 0},
        {@"class", api->GetInterfaceClass, 8},
        {@"subclass", api->GetInterfaceSubClass, 6},
        {@"protocol", api->GetInterfaceProtocol, 0x50},
        {@"endpoint count", api->GetNumEndpoints, 2}
    };
    for (size_t i = 0; i < sizeof(fields) / sizeof(fields[0]); i++) {
        UInt8 value = 0;
        kr = fields[i].get(_interface, &value);
        if (kr != kIOReturnSuccess) return GUInterfaceError(error, fields[i].name, kr);
        if (value != fields[i].expected)
            return GUFail(error, [NSString stringWithFormat:@"Unexpected NS58 %@: %u",
                fields[i].name, value]);
    }
    // IOUSBLib numbers its pipes from 1, independently of USB addresses.
    for (UInt8 ref = 1; ref <= 2; ref++) {
        UInt8 direction, number, type, interval;
        UInt16 maxPacket;
        kr = api->GetPipeProperties(_interface, ref, &direction, &number, &type, &maxPacket, &interval);
        if (kr != kIOReturnSuccess) return GUInterfaceError(error, @"GetPipeProperties", kr);
        if (type != kUSBBulk || number != 2 || maxPacket != 64)
            return GUFail(error, @"Unexpected NS58 bulk endpoint number, type or packet size");
        if (direction == kUSBIn && !_inputRef) _inputRef = ref;
        else if (direction == kUSBOut && !_outputRef) _outputRef = ref;
        else return GUFail(error, @"Expected one IN and one OUT NS58 bulk pipe");
    }
    return YES;
}

- (NSData *)receive:(NSString *)phase limit:(UInt32)limit error:(NSError **)error {
    NSMutableData *buffer = [NSMutableData dataWithLength:limit];
    UInt32 actual = limit;
    NSTimeInterval started = NSProcessInfo.processInfo.systemUptime;
    IOReturn kr = (*_interface)->ReadPipeTO(_interface, _inputRef, buffer.mutableBytes, &actual,
        GUTimeoutMS, GUTimeoutMS);
    NSTimeInterval ms = (NSProcessInfo.processInfo.systemUptime - started) * 1000;
    if (kr != kIOReturnSuccess) {
        // The count is still the requested capacity on error, not a measurement.
        GUInterfaceError(error, [NSString stringWithFormat:@"%@ IN 0x82 tag=%u (%.1f ms)", phase, _tag, ms], kr);
        [self close]; return nil;
    }
    if (actual > limit) {
        GUFail(error, [NSString stringWithFormat:@"%@ IN overrun: %u of %u bytes", phase, actual, limit]);
        [self close]; return nil;
    }
    buffer.length = actual;
    GUTrace([NSString stringWithFormat:@"IOUSBLib %@ IN 0x82 tag=%u received=%u/%u in %.1f ms",
        phase, _tag, actual, limit, ms]);
    return buffer;
}

- (NSData *)readCapacityWithError:(NSError **)error {
    const uint8_t cdb[10] = {0x25};
    return [self readCommand:cdb byteCount:8 error:error];
}

- (NSData *)readBlocksAtLBA:(uint32_t)lba count:(uint16_t)count error:(NSError **)error {
    if (count == 0 || (uint64_t)lba + count > 119) {
        GUFail(error, @"Read outside NS58 preflight bounds"); return nil;
    }
    const uint8_t cdb[10] = {0x28,0,(uint8_t)(lba>>24),(uint8_t)(lba>>16),(uint8_t)(lba>>8),(uint8_t)lba,
        0,(uint8_t)(count>>8),(uint8_t)count,0};
    return [self readCommand:cdb byteCount:(UInt32)count * 4096 error:error];
}

- (NSData *)readCommand:(const uint8_t *)cdb byteCount:(UInt32)count error:(NSError **)error {
    if (!_opened) { GUFail(error, @"USB transport is closed"); return nil; }
    BOOL capacity = cdb[0] == 0x25;
    if (!capacity && cdb[0] != 0x28) { GUFail(error, @"Only inspection commands are supported"); return nil; }

    // The only OUT transfer is a fixed read command wrapper. WritePipeTO
    // returns a status, not a byte count. Never infer a successful command
    // from this alone; require the exact data and a matching passing CSW.
    uint8_t cbw[31] = {0};
    memcpy(cbw, "USBC", 4); putLE32(cbw+4, ++_tag); putLE32(cbw+8, count);
    cbw[12] = 0x80; cbw[14] = 10; memcpy(cbw+15, cdb, 10);
    NSString *command = [NSString stringWithFormat:@"SCSI 0x%02x", cdb[0]];
    IOReturn kr = (*_interface)->WritePipeTO(_interface, _outputRef, cbw, sizeof(cbw),
        GUTimeoutMS, GUTimeoutMS);
    if (kr != kIOReturnSuccess) {
        GUInterfaceError(error, [NSString stringWithFormat:@"%@ CBW OUT 0x02 tag=%u", command, _tag], kr);
        [self close]; return nil;
    }
    // Keep the full-packet capacity diagnostic: an early 13-byte CSW
    // must reach the parser instead of overrunning an 8-byte buffer.
    NSData *data = [self receive:[command stringByAppendingString:@" data"]
        limit:capacity ? 64 : count error:error];
    if (!data) return nil;
    if (capacity) {
        data = [GUBOTResponse capacityPayloadFromPacket:data expectedTag:_tag error:error];
        if (!data) { [self close]; return nil; }
    } else if (data.length != count) {
        GUFail(error, [NSString stringWithFormat:@"READ(10) short data: %lu of %u bytes", data.length, count]);
        [self close]; return nil;
    }
    NSData *status = [self receive:[command stringByAppendingString:@" CSW"]
        limit:capacity ? 64 : 13 error:error];
    if (!status || ![GUBOTResponse validateCSW:status expectedTag:_tag error:error]) {
        [self close]; return nil;
    }
    return data;
}

- (BOOL)resetBulkOnlyTransportWithError:(NSError **)error {
    return GUFail(error, @"Transport reset disabled in the inspection-only IOUSBLib prototype");
}
- (BOOL)writeBlocksAtLBA:(uint32_t)lba data:(NSData *)data error:(NSError **)error {
    return GUFail(error, @"Firmware writes disabled in the inspection-only IOUSBLib prototype");
}
- (void)close {
    if (!_interface) return;
    if (_opened) {
        _opened = NO;
        IOReturn kr = (*_interface)->USBInterfaceClose(_interface);
        GUTrace([NSString stringWithFormat:@"IOUSBLib USBInterfaceClose result=0x%08x", (uint32_t)kr]);
    }
    (*_interface)->Release(_interface);
    _interface = NULL;
}
- (void)dealloc { [self close]; }
@end
