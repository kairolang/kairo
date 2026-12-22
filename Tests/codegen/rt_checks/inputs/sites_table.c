/* The four functions of Lib/rt/panic_sites.c over tables built by hand. */
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#include "sites.h"

#define TABLE(name, recs, n) static site_table name = {recs, recs + (n), 0, 0}

static const site recs[] = {
    {1, 10, 2, "a.k"}, {1, 10, 2, "a.k"}, {2, 4000000000u, 1, "a.k"}, {1, 11, 3, "b.k"}, {0, 0, 0, 0},
};
static const site other_recs[] = {{3, 1, 1, "c.k"}};
static site       none[1];

TABLE(own, recs, 5);
TABLE(twin, recs, 1);
TABLE(other, other_recs, 1);
TABLE(empty, none, 0);
TABLE(never, none, 0);

static void text(site_table *t, unsigned id) {
    char   b[128];
    size_t need = kairo_rt_sites_text(t, id, 0, 0);
    size_t n    = kairo_rt_sites_text(t, id, b, sizeof(b));
    printf("text %u: %zu %zu [%.*s]\n", id, need, n, (int)n, b);
}

static void find(site_table *t, unsigned id) {
    site s = {99, 99, 99, "untouched"};
    int  f = kairo_rt_sites_find(t, id, &s);
    printf("find %u: %d %u %s:%u:%u\n", id, f, s.id, s.file, s.line, s.col);
}

/* big enough that a walk holds the lock for most of the thread's time */
static site big[20000];
TABLE(wide, big, 20000);
static int stop;

static void *hold(void *arg) {
    site s;
    while (!__atomic_load_n(&stop, __ATOMIC_RELAXED)) {
        (void)kairo_rt_sites_find(&own, 12345, &s);
    }

    return arg;
}

/* a child forked while another thread is inside a lookup can still look up */
static int forks(void) {
    kairo_rt_sites_register(&wide);
    pthread_t t;
    pthread_create(&t, 0, hold, 0);
    int hung = 0;
    for (int i = 0; i < 200 && !hung; ++i) {
        pid_t p = fork();
        if (p == 0) {
            alarm(20);
            site s;
            _exit(kairo_rt_sites_find(&own, 3, &s) ? 0 : 1);
        }

        int status = 0;
        waitpid(p, &status, 0);
        hung = !WIFEXITED(status) || WEXITSTATUS(status) != 0;
    }

    __atomic_store_n(&stop, 1, __ATOMIC_RELAXED);
    pthread_join(t, 0);
    return hung;
}

int main(void) {
    /* a lookup adds the unit's own table: no registration ran */
    find(&own, 2);
    text(&own, 1);
    find(&own, 0);
    find(&own, 7);
    text(&own, 0);
    text(&own, 7);

    char b[8];
    memset(b, '#', sizeof(b));
    size_t n = kairo_rt_sites_text(&own, 1, b, 6);
    printf("cut: %zu [%.8s]\n", n, b);

    kairo_rt_sites_register(&own);
    kairo_rt_sites_register(&empty);
    kairo_rt_sites_register(&twin);
    kairo_rt_sites_register(&other);
    text(&own, 1);
    text(&own, 3);

    /* the twin was never listed, and a removed table stays removed */
    kairo_rt_sites_unregister(&own);
    kairo_rt_sites_register(&own);
    kairo_rt_sites_register(&twin);
    find(&own, 1);
    find(&own, 3);
    kairo_rt_sites_unregister(&never);
    kairo_rt_sites_unregister(&other);
    find(&own, 3);
    fflush(stdout);

    kairo_rt_sites_register(&other);
    site_table fresh = {other_recs, other_recs + 1, 0, 0};
    kairo_rt_sites_register(&fresh);
    printf("forks: %s\n", forks() ? "a child hung" : "ok");
    return 0;
}
