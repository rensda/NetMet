#ifndef CNETCOUNTERS_H
#define CNETCOUNTERS_H

#include <stdbool.h>
#include <stdint.h>

/// Reads the 64-bit byte counters of one network interface.
/// Returns false if the interface does not exist or cannot be read.
bool netmet_read_counters(uint32_t interface_index, uint64_t *received, uint64_t *sent);

#endif
