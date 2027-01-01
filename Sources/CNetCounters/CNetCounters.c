#include "CNetCounters.h"

#include <sys/types.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <net/if.h>
#include <net/if_mib.h>

// IFMIB_IFDATA rather than getifaddrs() or NET_RT_IFLIST2: for third-party
// apps those wrap at 4 GiB, and NET_RT_IFLIST2 also counts in 1 KiB steps.
static bool read_data(uint32_t interface_index, struct ifmibdata *data) {
    int mib[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, (int)interface_index, IFDATA_GENERAL};
    size_t size = sizeof(*data);
    return sysctl(mib, sizeof(mib) / sizeof(mib[0]), data, &size, NULL, 0) == 0 && size >= sizeof(*data);
}

bool netmet_read_counters(uint32_t interface_index, uint64_t *received, uint64_t *sent) {
    struct ifmibdata data;
    if (!read_data(interface_index, &data)) {
        return false;
    }
    *received = data.ifmd_data.ifi_ibytes;
    *sent = data.ifmd_data.ifi_obytes;
    return true;
}

bool netmet_read_link_counters(uint32_t interface_index, netmet_link_counters *counters) {
    struct ifmibdata data;
    if (!read_data(interface_index, &data)) {
        return false;
    }
    counters->received_packets = data.ifmd_data.ifi_ipackets;
    counters->sent_packets = data.ifmd_data.ifi_opackets;
    counters->received_errors = data.ifmd_data.ifi_ierrors;
    counters->sent_errors = data.ifmd_data.ifi_oerrors;
    counters->received_drops = data.ifmd_data.ifi_iqdrops;
    counters->sent_drops = data.ifmd_snd_drops;
    counters->bits_per_second = data.ifmd_data.ifi_baudrate;
    return true;
}
