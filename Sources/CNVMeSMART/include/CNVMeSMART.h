#ifndef CNVMESMART_H
#define CNVMESMART_H

#include <IOKit/IOKitLib.h>
#include <stdbool.h>
#include <stdint.h>

/// Reads the health log of an NVMe drive. `service` is the one with the property "NVMe SMART Capable".
/// Returns false if the drive does not answer. Needs no special rights.
bool netmet_nvme_read_health(io_service_t service, uint8_t *page);

enum { netmet_nvme_health_size = 512 };

#endif
