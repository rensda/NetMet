#include "CNVMeSMART.h"

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <string.h>

// Apple does not document this plug-in of macOS. The IDs and the layout are the ones that
// smartmontools and other open source tools use. There is more after `read_health`.
typedef struct {
    IUNKNOWN_C_GUTS;
    UInt16 version, revision;
    IOReturn (*read_health)(void *self, void *page);
} HealthInterface;

static CFUUIDRef client_type(void) {
    return CFUUIDGetConstantUUIDWithBytes(NULL, 0xAA, 0x0F, 0xA6, 0xF9, 0xC2, 0xD6, 0x45, 0x7F, 0xB1, 0x0B, 0x59, 0xA1, 0x32, 0x53, 0x29, 0x2F);
}

static CFUUIDRef interface_type(void) {
    return CFUUIDGetConstantUUIDWithBytes(NULL, 0xCC, 0xD1, 0xDB, 0x19, 0xFD, 0x9A, 0x4D, 0xAF, 0xBF, 0x95, 0x12, 0x45, 0x4B, 0x23, 0x0A, 0xB6);
}

bool netmet_nvme_read_health(io_service_t service, uint8_t *page) {
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    if (IOCreatePlugInInterfaceForService(service, client_type(), kIOCFPlugInInterfaceID, &plugin, &score) != kIOReturnSuccess
        || plugin == NULL) return false;

    bool success = false;
    HealthInterface **health = NULL;
    HRESULT found = (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(interface_type()), (LPVOID *)&health);
    if (found == S_OK && health != NULL) {
        // Larger than the answer, in case a later macOS has more to say.
        _Alignas(16) uint8_t answer[4096] = {0};
        success = (*health)->read_health(health, answer) == kIOReturnSuccess;
        if (success) memcpy(page, answer, netmet_nvme_health_size);
        (*health)->Release(health);
    }
    // Opened for every reading, so that nothing holds on to a drive that is being ejected.
    IODestroyPlugInInterface(plugin);
    return success;
}
