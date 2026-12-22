/* The panic site records and table as the compiler emits them, and the four
 * functions of Lib/rt/panic_sites.c a link unit calls. */
typedef struct site {
    unsigned    id, line, col;
    const char *file;
} site;

typedef struct site_table {
    const site        *first, *last;
    struct site_table *next;
    int                state;
} site_table;

void           kairo_rt_sites_register(site_table *own);
void           kairo_rt_sites_unregister(site_table *own);
_Bool          kairo_rt_sites_find(site_table *own, unsigned id, site *out);
__SIZE_TYPE__ kairo_rt_sites_text(site_table *own, unsigned id, char *out, __SIZE_TYPE__ cap);

/* this link unit's table over `recs`, registered while the unit is loaded */
#define UNIT_TABLE(recs)                                                                                        \
    __attribute__((visibility("hidden"))) site_table own = {recs, recs + sizeof(recs) / sizeof((recs)[0]), 0, 0}; \
    __attribute__((constructor)) static void unit_up(void) { kairo_rt_sites_register(&own); }                    \
    __attribute__((destructor)) static void unit_down(void) { kairo_rt_sites_unregister(&own); }
