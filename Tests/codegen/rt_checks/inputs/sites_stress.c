/* argv: the libraries, argv[i] the one built with -DLIB=i. The program is
 * linked against a library of its own (LIB=9), which is what binds every
 * library loaded later to one list. One thread per library loads and unloads
 * it while others look sites up. */
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>

#include "sites.h"

static const site recs[] = {{7, 3, 5, "host.k"}};
UNIT_TABLE(recs)

#define LIBS_MAX 8
#define ROUNDS 300
#define READERS 4

static const char *paths[LIBS_MAX];
static int         nlibs;
static int         loaders_done;
static int         bad;

static void fail(const char *what) {
    fprintf(stderr, "failed: %s\n", what);
    __atomic_store_n(&bad, 1, __ATOMIC_RELAXED);
}

static void *load(void *arg) {
    const char *path = (const char *)arg;
    for (int i = 0; i < ROUNDS; ++i) {
        void *h = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        if (!h) {
            fail(dlerror());
            break;
        }

        dlclose(h);
    }

    __atomic_add_fetch(&loaders_done, 1, __ATOMIC_RELEASE);
    return 0;
}

static void *look(void *arg) {
    unsigned lib = 0;
    (void)arg;
    while (__atomic_load_n(&loaders_done, __ATOMIC_ACQUIRE) < nlibs) {
        site s;
        if (!kairo_rt_sites_find(&own, 7, &s) || strcmp(s.file, "host.k") != 0 || s.line != 3) {
            fail("the program's own site");
        }

        if (kairo_rt_sites_find(&own, 9999, &s)) {
            fail("a site nothing has");
        }

        /* the text is made under the lock, so it may name a library that is
         * about to go */
        char     b[64];
        unsigned n = lib++ % (unsigned)nlibs + 1;
        size_t   k = kairo_rt_sites_text(&own, n * 100 + 1, b, sizeof(b) - 1);
        if (k >= sizeof(b)) {
            fail("length");
        } else if (k != 0) {
            char want[64];
            b[k] = 0;
            snprintf(want, sizeof(want), " at lib%u.k:%u:1", n, n);
            if (strcmp(b, want) != 0) {
                fail(b);
            }
        }
    }

    return 0;
}

int main(int argc, char **argv) {
    pthread_t t[LIBS_MAX + READERS];
    nlibs = argc - 1;
    for (int i = 0; i < nlibs; ++i) {
        paths[i] = argv[i + 1];
    }

    /* one list: the program finds a site of a library it loaded, and not
     * after the library is gone */
    void *h = dlopen(paths[0], RTLD_NOW | RTLD_LOCAL);
    site  s;
    if (!h || !kairo_rt_sites_find(&own, 102, &s) || s.line != 1 || s.col != 2) {
        fail("a loaded library's site");
        return 1;
    }

    printf("loaded: %s:%u:%u\n", s.file, s.line, s.col);
    dlclose(h);
    printf("unloaded: %s\n", kairo_rt_sites_find(&own, 102, &s) ? "found" : "gone");
    fflush(stdout);

    for (int i = 0; i < nlibs; ++i) {
        pthread_create(&t[i], 0, load, (void *)paths[i]);
    }

    for (int i = 0; i < READERS; ++i) {
        pthread_create(&t[nlibs + i], 0, look, 0);
    }

    for (int i = 0; i < nlibs + READERS; ++i) {
        pthread_join(t[i], 0);
    }

    puts(bad ? "stress: failed" : "stress: ok");
    return bad;
}
