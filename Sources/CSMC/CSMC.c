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

enum { kCallSelector = 2, kReadKey = 5, kGetKeyAtIndex = 8, kGetKeyInfo = 9 };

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

/// Finds out how to read a key. Every type in use here has four bytes.
static bool read_info(io_connect_t connection, const char *key, const char *type, SMCKeyInfo *info) {
    if (connection == 0 || strlen(key) != 4) return false;
    SMCMessage input = {0}, output;
    input.key = code(key);
    input.command = kGetKeyInfo;
    if (!call(connection, &input, &output) || output.info.size != 4 || output.info.type != code(type)) return false;
    *info = output.info;
    return true;
}

static bool read_bytes(io_connect_t connection, const char *key, SMCKeyInfo info, uint8_t bytes[4]) {
    SMCMessage input = {0}, output;
    input.key = code(key);
    input.info = info;
    input.command = kReadKey;
    if (!call(connection, &input, &output)) return false;
    memcpy(bytes, output.bytes, 4);
    return true;
}

static bool read_float(io_connect_t connection, const char *key, SMCKeyInfo info, float *value) {
    uint8_t bytes[4];
    if (!read_bytes(connection, key, info, bytes)) return false;
    memcpy(value, bytes, sizeof(*value));
    return isfinite(*value);
}

bool netmet_smc_read_float(io_connect_t connection, const char *key, float *value) {
    SMCKeyInfo info;
    return read_info(connection, key, "flt ", &info) && read_float(connection, key, info, value);
}

bool netmet_smc_read_known_float(io_connect_t connection, const char *key, float *value) {
    if (connection == 0 || strlen(key) != 4) return false;
    SMCKeyInfo info = {.size = sizeof(*value), .type = code("flt ")};
    return read_float(connection, key, info, value);
}

void netmet_smc_list_keys(io_connect_t connection, void (^handler)(const char *key)) {
    SMCKeyInfo info;
    uint8_t bytes[4];
    if (!read_info(connection, "#KEY", "ui32", &info) || !read_bytes(connection, "#KEY", info, bytes)) return;
    // Unlike the floating point values, the count has its highest byte first.
    uint32_t count = (uint32_t)bytes[0] << 24 | (uint32_t)bytes[1] << 16 | (uint32_t)bytes[2] << 8 | bytes[3];
    // Macs have a few thousand keys. A count beyond any reason would block the app for minutes.
    if (count > 20000) return;

    for (uint32_t index = 0; index < count; index++) {
        SMCMessage input = {0}, output;
        input.data32 = index;
        input.command = kGetKeyAtIndex;
        if (!call(connection, &input, &output)) continue;
        const char key[] = {(char)(output.key >> 24), (char)(output.key >> 16), (char)(output.key >> 8), (char)output.key, 0};
        handler(key);
    }
}
