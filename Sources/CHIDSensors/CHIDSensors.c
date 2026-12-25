#include "CHIDSensors.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/hidsystem/IOHIDEventSystemClient.h>
#include <IOKit/hidsystem/IOHIDServiceClient.h>
#include <stdbool.h>
#include <stdint.h>

// Apple does not document these functions. Chromium, macmon and others declare them
// the same way. Weak, so that NetMet still starts if a later macOS drops them.
#define PRIVATE extern __attribute__((weak_import))
PRIVATE IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
PRIVATE int IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef matching);
PRIVATE CFTypeRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef service, int64_t type, int32_t options, int64_t timeout);
PRIVATE double IOHIDEventGetFloatValue(CFTypeRef event, int32_t field);

enum { kAppleVendorPage = 0xff00, kTemperatureSensorUsage = 5, kTemperatureEvent = 15 };

static CFDictionaryRef temperature_sensors(void) {
    const int page = kAppleVendorPage, usage = kTemperatureSensorUsage;
    CFNumberRef pageNumber = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &page);
    CFNumberRef usageNumber = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &usage);
    const void *keys[] = {CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage")};
    const void *values[] = {pageNumber, usageNumber};
    CFDictionaryRef result = CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
                                                &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFRelease(pageNumber);
    CFRelease(usageNumber);
    return result;
}

static bool read_name(IOHIDServiceClientRef sensor, char *name, CFIndex size) {
    CFTypeRef product = IOHIDServiceClientCopyProperty(sensor, CFSTR("Product"));
    if (product == NULL) return false;
    bool found = CFGetTypeID(product) == CFStringGetTypeID()
        && CFStringGetCString((CFStringRef)product, name, size, kCFStringEncodingUTF8);
    CFRelease(product);
    return found;
}

void netmet_hid_read_temperatures(void (^handler)(const char *name, double celsius)) {
    if (IOHIDEventSystemClientCreate == NULL || IOHIDEventSystemClientSetMatching == NULL
        || IOHIDServiceClientCopyEvent == NULL || IOHIDEventGetFloatValue == NULL) return;
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (client == NULL) return;
    CFDictionaryRef matching = temperature_sensors();
    IOHIDEventSystemClientSetMatching(client, matching);
    CFRelease(matching);

    CFArrayRef sensors = IOHIDEventSystemClientCopyServices(client);
    CFIndex count = sensors == NULL ? 0 : CFArrayGetCount(sensors);
    for (CFIndex index = 0; index < count; index++) {
        IOHIDServiceClientRef sensor = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(sensors, index);
        char name[128];
        if (!read_name(sensor, name, sizeof(name))) continue;
        CFTypeRef event = IOHIDServiceClientCopyEvent(sensor, kTemperatureEvent, 0, 0);
        if (event == NULL) continue;
        // The upper half of a field number is the type of the event.
        handler(name, IOHIDEventGetFloatValue(event, kTemperatureEvent << 16));
        CFRelease(event);
    }
    if (sensors != NULL) CFRelease(sensors);
    CFRelease(client);
}
