#include "CSMC.h"

#include <math.h>
#include <stdint.h>
#include <string.h>

// Apple does not document this interface. The layout is the one that Stats,
// macmon and other open source monitors use. Reading needs no special rights.
typedef struct { uint8_t major, minor, build, reserved; uint16_t release; } SMCVersion;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, memory; } SMCLimits;
typedef struct { uint32_t size, type; uint8_t attributes; } SMCKeyInfo;
typedef struct {
    uint32_t key;
    SMCVersion version;
    SMCLimits limits;
    SMCKeyInfo info;
    uint8_t result, status, command;
    uint32_t data32;
    uint8_t bytes[32];
} SMCMessage;
_Static_assert(sizeof(SMCMessage) == 80, "The SMC expects exactly 80 bytes");

enum { kCallSelector = 2, kReadKey = 5, kGetKeyInfo = 9 };

static uint32_t code(const char *text) {
    const uint8_t *c = (const uint8_t *)text;
    return (uint32_t)c[0] << 24 | (uint32_t)c[1] << 16 | (uint32_t)c[2] << 8 | c[3];
}

static bool call(io_connect_t connection, const SMCMessage *input, SMCMessage *output) {
    size_t size = sizeof(*output);
    memset(output, 0, size);
    return IOConnectCallStructMethod(connection, kCallSelector, input, sizeof(*input), output, &size) == KERN_SUCCESS
        && output->result == 0;
}

io_connect_t netmet_smc_open(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service == 0) return 0;
    io_connect_t connection = 0;
    if (IOServiceOpen(service, mach_task_self(), 0, &connection) != KERN_SUCCESS) connection = 0;
    IOObjectRelease(service);
    return connection;
}

bool netmet_smc_read_float(io_connect_t connection, const char *key, float *value) {
    if (connection == 0 || strlen(key) != 4) return false;
    SMCMessage input = {0}, output;
    input.key = code(key);
    input.command = kGetKeyInfo;
    if (!call(connection, &input, &output) || output.info.size != sizeof(*value) || output.info.type != code("flt ")) return false;

    input.info = output.info;
    input.command = kReadKey;
    if (!call(connection, &input, &output)) return false;
    memcpy(value, output.bytes, sizeof(*value));
    return isfinite(*value);
}
