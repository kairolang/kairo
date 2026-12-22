/* Names every function of Lib/rt/panic_sites.c; rt_sites(0) calls none. */
#include "sites.h"

static site_table own;

int rt_sites(int n) {
    if (n) {
        site s;
        char b[8];
        kairo_rt_sites_register(&own);
        kairo_rt_sites_unregister(&own);
        return (int)kairo_rt_sites_text(&own, n, b, sizeof(b)) + kairo_rt_sites_find(&own, n, &s);
    }

    return 0;
}
