#ifndef CSMC_H
#define CSMC_H

#include <IOKit/IOKitLib.h>
#include <stdbool.h>

/// Connects to the System Management Controller, the chip that measures power.
/// Returns 0 if there is none, as in a virtual machine.
io_connect_t netmet_smc_open(void);

/// Reads a floating point value such as "PSTR". Returns false if the key does not exist.
bool netmet_smc_read_float(io_connect_t connection, const char *key, float *value);

#endif
