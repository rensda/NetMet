#ifndef CSMC_H
#define CSMC_H

#include <IOKit/IOKitLib.h>
#include <stdbool.h>

/// Connects to the System Management Controller, the chip that measures power and temperatures.
/// Returns 0 if there is none, as in a virtual machine.
io_connect_t netmet_smc_open(void);

/// Reads a floating point value such as "PSTR". Returns false if the key does not exist.
bool netmet_smc_read_float(io_connect_t connection, const char *key, float *value);

/// Does the same in half the time, but only for keys that netmet_smc_read_float has read before.
bool netmet_smc_read_known_float(io_connect_t connection, const char *key, float *value);

/// Calls `handler` with the name of every key. Takes one request per key, a few thousand in all.
void netmet_smc_list_keys(io_connect_t connection, void (^handler)(const char *key));

#endif
