#import "AppleHIDTemperatureBridge.h"

#import <CoreFoundation/CoreFoundation.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>

// IOHIDEventSystemClient is the native source used by macOS thermal utilities
// for descriptive Apple Silicon sensor products. Some client declarations are
// not included in Swift's IOKit module, so this small Objective-C boundary keeps
// the SPI isolated and lets the Swift reader degrade cleanly when unavailable.
typedef struct __IOHIDEvent *EirloHIDEventRef;
typedef struct __IOHIDServiceClient *EirloHIDServiceClientRef;

typedef double EirloHIDFloat;

extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern int IOHIDEventSystemClientSetMatching(
    IOHIDEventSystemClientRef client,
    CFDictionaryRef matching
);
extern EirloHIDEventRef IOHIDServiceClientCopyEvent(
    EirloHIDServiceClientRef service,
    int64_t type,
    int32_t options,
    int64_t timestamp
);
extern CFTypeRef _Nullable IOHIDServiceClientCopyProperty(
    EirloHIDServiceClientRef service,
    CFStringRef property
);
extern EirloHIDFloat IOHIDEventGetFloatValue(EirloHIDEventRef event, int32_t field);

static const int32_t EirloHIDEventTypeTemperature = 15;
static const int32_t EirloHIDTemperatureField = EirloHIDEventTypeTemperature << 16;

@interface EirloHIDTemperatureService : NSObject
@property(nonatomic, assign, readonly) EirloHIDServiceClientRef service;
@property(nonatomic, copy, readonly) NSString *product;
- (instancetype)initWithService:(EirloHIDServiceClientRef)service
                         product:(NSString *)product;
@end

@implementation EirloHIDTemperatureService
- (instancetype)initWithService:(EirloHIDServiceClientRef)service
                         product:(NSString *)product {
    self = [super init];
    if (self != nil) {
        _service = service;
        _product = [product copy];
    }
    return self;
}
@end

static NSArray<EirloHIDTemperatureService *> *EirloTemperatureServices(void) {
    static IOHIDEventSystemClientRef client;
    static CFArrayRef retainedServices;
    static NSArray<EirloHIDTemperatureService *> *descriptors;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSDictionary *matching = @{
            @"PrimaryUsagePage": @0xff00,
            @"PrimaryUsage": @0x0005
        };
        client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
        if (client == NULL) {
            return;
        }
        IOHIDEventSystemClientSetMatching(client, (__bridge CFDictionaryRef)matching);
        retainedServices = IOHIDEventSystemClientCopyServices(client);
        if (retainedServices == NULL) {
            descriptors = @[];
            return;
        }

        NSMutableArray<EirloHIDTemperatureService *> *items = [NSMutableArray array];
        CFIndex count = CFArrayGetCount(retainedServices);
        for (CFIndex index = 0; index < count; index++) {
            EirloHIDServiceClientRef service =
                (EirloHIDServiceClientRef)CFArrayGetValueAtIndex(retainedServices, index);
            CFTypeRef productProperty = IOHIDServiceClientCopyProperty(service, CFSTR("Product"));
            if (productProperty == NULL) {
                continue;
            }
            NSString *product = CFBridgingRelease(productProperty);
            if (![product isKindOfClass:NSString.class] || product.length == 0) {
                continue;
            }
            [items addObject:[[EirloHIDTemperatureService alloc] initWithService:service
                                                                         product:product]];
        }
        descriptors = [items copy];
        // Internal thermal services are fixed for the lifetime of this process.
        // Keep the client and service objects alive, and cache immutable product
        // metadata so a safety refresh only asks for changing event values.
    });
    return descriptors ?: @[];
}

NSArray<NSString *> *EirloCopyHIDTemperatureSensorProducts(void) {
    NSArray<EirloHIDTemperatureService *> *services = EirloTemperatureServices();
    NSMutableArray<NSString *> *products = [NSMutableArray arrayWithCapacity:services.count];
    for (EirloHIDTemperatureService *descriptor in services) {
        [products addObject:descriptor.product];
    }
    return products;
}

static NSDictionary<NSString *, NSNumber *> *EirloCopyHIDTemperatureSensorsFiltered(
    NSSet<NSString *> *products
) {
    NSArray<EirloHIDTemperatureService *> *services = EirloTemperatureServices();
    if (services.count == 0) {
        return @{};
    }

    NSMutableDictionary<NSString *, NSNumber *> *readings =
        [NSMutableDictionary dictionaryWithCapacity:services.count];
    for (EirloHIDTemperatureService *descriptor in services) {
        if (products != nil && ![products containsObject:descriptor.product]) {
            continue;
        }
        EirloHIDEventRef event = IOHIDServiceClientCopyEvent(
            descriptor.service,
            EirloHIDEventTypeTemperature,
            0,
            0
        );
        if (event == NULL) {
            continue;
        }
        double value = IOHIDEventGetFloatValue(event, EirloHIDTemperatureField);
        CFRelease(event);
        if (isfinite(value)) {
            readings[descriptor.product] = @(value);
        }
    }

    return readings;
}

NSDictionary<NSString *, NSNumber *> *EirloCopyHIDTemperatureSensors(void) {
    return EirloCopyHIDTemperatureSensorsFiltered(nil);
}

NSDictionary<NSString *, NSNumber *> *EirloCopyHIDTemperatureSensorsMatchingProducts(
    NSSet<NSString *> *products
) {
    return EirloCopyHIDTemperatureSensorsFiltered(products);
}
