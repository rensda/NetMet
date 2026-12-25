#include "CNetCounters.h"

#include <sys/types.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <net/if.h>
#include <net/if_mib.h>

// IFMIB_IFDATA rather than getifaddrs() or NET_RT_IFLIST2: for third-party
// apps those wrap at 4 GiB, and NET_RT_IFLIST2 also counts in 1 KiB steps.
bool netmet_read_counters(uint32_t interface_index, uint64_t *received, uint64_t *sent) {
    int mib[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, (int)interface_index, IFDATA_GENERAL};
    struct ifmibdata data;
    size_t size = sizeof(data);
    if (sysctl(mib, sizeof(mib) / sizeof(mib[0]), &data, &size, NULL, 0) != 0 || size < sizeof(data)) {
        return false;
    }
    *received = data.ifmd_data.ifi_ibytes;
    *sent = data.ifmd_data.ifi_obytes;
    return true;
}
