/*
 * 56_network_media: each hardware network interface's link media and
 * counters, as format 1 JSON Lines.
 *
 * Output contract: FORMAT.md beside this file. The registry side of every
 * network adapter (driver, IOLinkSpeed, IOLinkStatus, the USB device it sits
 * on) is in 50_registry_snapshot: join on `id`. This probe keeps what the
 * registry does not publish. The DriverKit ECM driver used by the common
 * Realtek gigabit adapters leaves IOLinkSpeed at 0 (measured: 0 in every one
 * of its snapshot entries, live link or not), and the negotiated Ethernet
 * speed and duplex are then only in the network stack's media words, the
 * same ones `ifconfig` prints.
 *
 * After the header line it writes, in this order:
 *   interface        once per interface that has a registry entry (an
 *                    IONetworkInterface with that BSD name), in the
 *                    kernel's interface-list order: its flags, if_data64
 *                    and media
 *   skipped_summary  how many interfaces were not written: no registry
 *                    entry (tunnels, bridges, loopback) or one that is not
 *                    an IONetworkInterface. Their names are not written
 * then the footer.
 *
 * Read only. The media words come from SIOCGIFXMEDIA (SIOCGIFMEDIA when
 * that is refused), the same read `ifconfig` makes without privileges.
 * Nothing is set and no interface is opened.
 *
 * Privacy: no addresses of any kind are written (no IP, no link-layer
 * address: the routing messages that carry them are read for their
 * header only), and only interfaces backed by hardware are named, so VPN and
 * tunnel interfaces do not appear. The Mac's own identifiers are withheld as
 * in every probe, should one ever appear here.
 */
#include <errno.h>
#include <stddef.h>
#include <net/if.h>
#include <net/if_media.h>
#include <net/route.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/sockio.h>
#include <sys/sysctl.h>

#include "probe_json.h"

#define PROBE_NAME "56_network_media"
/* The small probes share one cap, far above what they write, so a runaway
   stops with reason "byte_cap" in its footer rather than being discarded
   whole by the app's output limit. */
#define BYTE_CAP (4ULL * 1024 * 1024)
/* More media words than any driver publishes (an Aquantia 10 GbE lists
   under 30); a longer list is written cut, with "media_truncated" true. */
#define MEDIA_MAX 256

static pj_writer W;
static pj_ids g_ids;

static void failure(const char *what, int err) {
    W.failures++;
    if (!pj_record_begin(&W, "failure")) return;
    pj_field(&W, "what");
    pj_text(&W, what);
    pj_field(&W, "errno");
    pj_fmt(&W, "%d", err);
    pj_record_end(&W);
}

static void field_u64(const char *name, unsigned long long v) {
    pj_field(&W, name);
    pj_fmt(&W, "%llu", v);
}

static void field_word(const char *name, int v) {
    pj_field(&W, name);
    pj_fmt(&W, "\"%08x\"", (unsigned)v);
}

/* The IONetworkInterface registered under this BSD name, or 0. */
static io_service_t registry_interface(const char *name) {
    CFMutableDictionaryRef match = IOBSDNameMatching(kIOMainPortDefault, 0, name);
    if (!match) return 0;
    return IOServiceGetMatchingService(kIOMainPortDefault, match); /* consumes match */
}

/* One media request. Returns 0 or the errno; on success fills req and words
   (*count of them, at most MEDIA_MAX) and *total (what the driver has). */
static int read_media(int sock, unsigned long cmd, const char *name, struct ifmediareq *req, int *words, int *count, int *total) {
    memset(req, 0, sizeof *req);
    strlcpy(req->ifm_name, name, sizeof req->ifm_name);
    if (ioctl(sock, cmd, req) != 0) return errno;
    *total = req->ifm_count;
    *count = 0;
    if (req->ifm_count > 0) {
        int want = req->ifm_count < MEDIA_MAX ? req->ifm_count : MEDIA_MAX;
        struct ifmediareq again;
        memset(&again, 0, sizeof again);
        strlcpy(again.ifm_name, name, sizeof again.ifm_name);
        again.ifm_count = want;
        again.ifm_ulist = words;
        /* Cleared each time: the buffer is shared between interfaces. */
        memset(words, 0, sizeof(int) * MEDIA_MAX);
        if (ioctl(sock, cmd, &again) != 0) return errno;
        *req = again;
        /* Some drivers report a count of 256 and fill only the first few
           slots (measured: the DriverKit ECM and Wi-Fi drivers on the M5,
           2026-12-07). Zero is no media word (it has no network type), so
           trailing zeros are unfilled slots, not media, and are not written. */
        *count = want;
        while (*count > 0 && words[*count - 1] == 0) (*count)--;
    }
    return 0;
}

static void write_media(int sock, const char *name) {
    static int words[MEDIA_MAX];
    struct ifmediareq req;
    int count = 0, total = 0;
    const char *used = "SIOCGIFXMEDIA";
    int err = read_media(sock, SIOCGIFXMEDIA, name, &req, words, &count, &total);
    pj_field(&W, "xmedia_errno");
    pj_fmt(&W, "%d", err);
    if (err != 0) {
        used = "SIOCGIFMEDIA";
        err = read_media(sock, SIOCGIFMEDIA, name, &req, words, &count, &total);
        pj_field(&W, "media_errno");
        pj_fmt(&W, "%d", err);
    }
    /* An interface with no media (EOPNOTSUPP, EINVAL) is a measured answer,
       not a failure: Wi-Fi and virtual interfaces have none to report. */
    if (err != 0) return;
    pj_field(&W, "media_ioctl");
    pj_text(&W, used);
    field_word("current", req.ifm_current);
    field_word("mask", req.ifm_mask);
    field_word("status", req.ifm_status);
    field_word("active", req.ifm_active);
    pj_field(&W, "supported");
    pj_raw(&W, "[", 1);
    for (int i = 0; i < count; i++) pj_fmt(&W, "%s\"%08x\"", i ? "," : "", (unsigned)words[i]);
    pj_raw(&W, "]", 1);
    pj_field(&W, "count_reported");
    pj_fmt(&W, "%d", total);
    pj_field(&W, "media_truncated");
    pj_lit(&W, total > MEDIA_MAX ? "true" : "false");
}

static void write_interface(int sock, const struct if_msghdr2 *m, io_service_t entry, const char *name) {
    uint64_t id = 0;
    if (!pj_entry_id(&W, entry, &id)) return;
    if (!pj_record_begin(&W, "interface")) return;
    pj_field(&W, "name");
    pj_text(&W, name);
    pj_field(&W, "index");
    pj_fmt(&W, "%u", (unsigned)m->ifm_index);
    pj_field(&W, "id");
    pj_fmt(&W, "\"0x%llx\"", (unsigned long long)id);
    pj_field(&W, "class");
    CFStringRef cls = IOObjectCopyClass(entry);
    if (cls) {
        pj_cfstring(&W, cls);
        CFRelease(cls);
    } else {
        pj_lit(&W, "null");
    }
    field_word("flags", m->ifm_flags);
    const struct if_data64 *d = &m->ifm_data;
    pj_field(&W, "if_data");
    pj_fmt(&W, "{\"type\":%u,\"physical\":%u,\"mtu\":%u,\"baudrate\":%llu,"
               "\"ipackets\":%llu,\"ierrors\":%llu,\"opackets\":%llu,\"oerrors\":%llu,"
               "\"collisions\":%llu,\"ibytes\":%llu,\"obytes\":%llu,\"imcasts\":%llu,"
               "\"omcasts\":%llu,\"iqdrops\":%llu,\"noproto\":%llu}",
           (unsigned)d->ifi_type, (unsigned)d->ifi_physical, (unsigned)d->ifi_mtu,
           (unsigned long long)d->ifi_baudrate,
           (unsigned long long)d->ifi_ipackets, (unsigned long long)d->ifi_ierrors,
           (unsigned long long)d->ifi_opackets, (unsigned long long)d->ifi_oerrors,
           (unsigned long long)d->ifi_collisions, (unsigned long long)d->ifi_ibytes,
           (unsigned long long)d->ifi_obytes, (unsigned long long)d->ifi_imcasts,
           (unsigned long long)d->ifi_omcasts, (unsigned long long)d->ifi_iqdrops,
           (unsigned long long)d->ifi_noproto);
    write_media(sock, name);
    pj_record_end(&W);
}

int main(void) {
    pj_init(&W, stdout, BYTE_CAP);
    /* The Mac's own identifiers are withheld here too; a lookup that failed
       means a header, a stopped footer and nothing else (FORMAT.md). */
    if (!pj_privacy_begin(&W, &g_ids, PROBE_NAME)) return 0;

    int mib[6] = {CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0};
    size_t len = 0;
    char *buf = NULL;
    int list_err = 0, got = 0;
    /* The list can grow between the size call and the read (an adapter
       plugged in): ENOMEM means ask again. errno is kept at the call that
       failed, so the failure record never carries a stale one. */
    for (int attempt = 0; attempt < 4; attempt++) {
        if (sysctl(mib, 6, NULL, &len, NULL, 0) != 0) {
            list_err = errno;
            break;
        }
        len += len / 4 + 1024;
        free(buf);
        buf = pj_xmalloc(len);
        if (sysctl(mib, 6, buf, &len, NULL, 0) == 0) {
            got = 1;
            break;
        }
        list_err = errno;
        if (list_err != ENOMEM) break;
    }
    if (!got || len == 0) {
        /* A list read that succeeded with no bytes has no errno: 0. */
        failure("interface_list", got ? 0 : list_err);
        free(buf);
        pj_footer(&W, W.capped ? "byte_cap" : NULL);
        return 0;
    }

    int sock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock < 0) {
        /* No media can be read, so no interface is written or counted. */
        failure("socket", errno);
        free(buf);
        pj_footer(&W, W.capped ? "byte_cap" : NULL);
        return 0;
    }
    unsigned long long skipped = 0;
    for (char *p = buf; p < buf + len && !W.capped;) {
        /* Every routing message starts with the same 4 bytes: its length,
           version and type; the version must be RTM_VERSION, which also
           catches a walk that has slipped into the middle of a message.
           Address messages that follow an interface's are
           smaller than an interface header, so only those 4 bytes are
           required of every message; an interface message must hold a whole
           if_msghdr2. A message that claims less than the common header,
           runs past the end, or is an interface message too short for its
           header means the list is cut or malformed: the interfaces after it
           are unknown, which the file says rather than reading as complete. */
        const size_t common = offsetof(struct if_msghdr, ifm_addrs);
        size_t left = (size_t)(buf + len - p);
        const struct if_msghdr *h = (const struct if_msghdr *)p;
        if (left < common || h->ifm_msglen < common || h->ifm_msglen > left || h->ifm_version != RTM_VERSION ||
            (h->ifm_type == RTM_IFINFO2 && h->ifm_msglen < sizeof(struct if_msghdr2))) {
            failure("interface_list_truncated", 0);
            break;
        }
        if (h->ifm_type == RTM_IFINFO2) {
            const struct if_msghdr2 *m = (const struct if_msghdr2 *)p;
            char name[IF_NAMESIZE];
            if (!if_indextoname(m->ifm_index, name)) {
                failure("interface_name", errno);
            } else {
                io_service_t entry = registry_interface(name);
                /* Only a network interface entry counts: IOBSDNameMatching
                   matches any entry carrying that BSD name. */
                if (!entry || !IOObjectConformsTo(entry, "IONetworkInterface")) {
                    skipped++;
                } else {
                    write_interface(sock, m, entry, name);
                }
                if (entry) IOObjectRelease(entry);
            }
        }
        p += h->ifm_msglen;
    }
    close(sock);
    free(buf);
    if (!W.capped && pj_record_begin(&W, "skipped_summary")) {
        field_u64("interfaces_not_written", skipped);
        pj_record_end(&W);
    }
    pj_footer(&W, W.capped ? "byte_cap" : NULL);
    return 0;
}
