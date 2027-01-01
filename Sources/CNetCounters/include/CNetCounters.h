#ifndef CNETCOUNTERS_H
#define CNETCOUNTERS_H

#include <stdbool.h>
#include <stdint.h>

/// Reads the 64-bit byte counters of one network interface.
/// Returns false if the interface does not exist or cannot be read.
bool netmet_read_counters(uint32_t interface_index, uint64_t *received, uint64_t *sent);

/// What went through an interface in packets, and what went wrong.
typedef struct {
    uint64_t received_packets;
    uint64_t sent_packets;
    uint64_t received_errors;
    uint64_t sent_errors;
    /// Dropped although they arrived without an error.
    uint64_t received_drops;
    /// Dropped from the queue before they were sent. macOS only counts 32 bits.
    uint32_t sent_drops;
    /// The speed of the connection, 0 if unknown.
    uint64_t bits_per_second;
} netmet_link_counters;

/// Returns false if the interface does not exist or cannot be read.
bool netmet_read_link_counters(uint32_t interface_index, netmet_link_counters *counters);

#endif
