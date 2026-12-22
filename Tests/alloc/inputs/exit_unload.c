// Loads the library named by argv[1], has a thread open scopes in it, unloads
// it while the thread lives and lets the thread end: the exit must not call
// into the unmapped library. A library with a thread of its own (start_worker,
// exit_lib_worker.c) is unloaded while that thread is held in the exit hook, at
// its call of pthread_setspecific. Exit codes: 1 dlopen failed (dlerror on
// stderr), 2 no symbol, 3 the library stayed mapped, so nothing was proven.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static sem_t used, unloaded, held, go;
static void (*use)(void);

static pthread_key_t last_key, hook_key;
static int           hold;

static int (*next_set)(pthread_key_t, const void *);

// dlsym takes the loader's lock, and dlclose holds it while it waits for a
// thread to get through here. The runtime may set a key before main, on one
// thread
static void look_up(void) {
    if (!next_set) { next_set = (int (*)(pthread_key_t, const void *))dlsym(RTLD_NEXT, "pthread_setspecific"); }
}

int pthread_setspecific(pthread_key_t key, const void *value) {
    look_up();
    last_key = key;
    if (hold && key == hook_key) {
        hold = 0;
        sem_post(&held);
        sem_wait(&go);
    }
    return next_set(key, value);
}

static void let_go(void) { sem_post(&go); }

static int mapped(const char *path) {
    char  line[4096];
    int   found = 0;
    FILE *f     = fopen("/proc/self/maps", "r");
    while (fgets(line, sizeof line, f)) {
        if (strstr(line, path)) { found = 1; }
    }
    fclose(f);
    return found;
}

static void *work(void *arg) {
    use();
    sem_post(&used);
    sem_wait(&unloaded);
    return arg;
}

int main(int argc, char **argv) {
    if (argc < 2) return 1;
    alarm(60);
    look_up();
    sem_init(&used, 0, 0);
    sem_init(&unloaded, 0, 0);
    sem_init(&held, 0, 0);
    sem_init(&go, 0, 0);
    for (int i = 0; i < 20; ++i) {
        void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
        use = (void (*)(void))dlsym(h, "use_scopes");
        if (!use) return 2;
        pthread_t t;
        pthread_create(&t, 0, work, 0);
        sem_wait(&used);
        void (*start)(void (*)(void)) = (void (*)(void (*)(void)))dlsym(h, "start_worker");
        if (start) {
            hook_key = last_key; // the hook is armed after the storage is made
            hold     = 1;
            start(let_go);
            sem_wait(&held);
        }
        dlclose(h);
        if (mapped("libexit.so")) return 3;
        sem_post(&unloaded);
        pthread_join(t, 0);
    }
    puts("ok");
    return 0;
}
