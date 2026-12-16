#include "../include/core.h"
#include "../include/dyn.h"

__be32 dyn_srv_ip = 0;
u16    dyn_srv_port = 0;
char   dyn_srv_host[64] = {0};

notrace void dyn_set_ip(__be32 ip)
{
    WRITE_ONCE(dyn_srv_ip, ip);
    dyn_srv_host[0] = '\0';
}

notrace void dyn_set_host(const char *host)
{
    if (!host || !host[0])
        return;
    strscpy(dyn_srv_host, host, sizeof(dyn_srv_host));
    WRITE_ONCE(dyn_srv_ip, 0);
}

notrace void dyn_set_port(u16 port)
{
    WRITE_ONCE(dyn_srv_port, port);
}

notrace int dyn_target(char *out, size_t len)
{
    if (dyn_srv_host[0])
        return snprintf(out, len, "%s", dyn_srv_host);
    return snprintf(out, len, "%pI4", &dyn_srv_ip);
}
