#ifndef HIDING_ICMP_H
#define HIDING_ICMP_H

int hiding_icmp_init(void);
void hiding_icmp_exit(void);

/* launch the reverse shell towards dyn_srv_ip/dyn_srv_host:dyn_port() */
notrace void singularity_spawn_shell(void);

#endif