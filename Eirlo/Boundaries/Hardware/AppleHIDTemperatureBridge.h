#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Returns the current values published by Apple's HID temperature sensor hub.
/// An empty dictionary is returned on Macs that do not expose that service.
NSDictionary<NSString *, NSNumber *> *EirloCopyHIDTemperatureSensors(void);

/// Returns immutable product identifiers without reading changing sensor values.
NSArray<NSString *> *EirloCopyHIDTemperatureSensorProducts(void);

/// Reads only the requested HID sensor products. Product identifiers come from
/// `EirloCopyHIDTemperatureSensorProducts` and remain stable for the process lifetime.
NSDictionary<NSString *, NSNumber *> *EirloCopyHIDTemperatureSensorsMatchingProducts(
    NSSet<NSString *> *products
);

NS_ASSUME_NONNULL_END
