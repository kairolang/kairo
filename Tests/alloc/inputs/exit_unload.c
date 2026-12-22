// Loads the library named by argv[1], has a thread open scopes in it, unloads
// it while the thread lives and lets the thread end: the exit must not call
// into the unmapped library. Exit codes: 1 dlopen failed (dlerror on stderr),
// 2 no symbol, 3 the library stayed mapped, so nothing was proven.
#include <dlfcn.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdio.h>
#include <string.h>

static sem_t used, unloaded;
static void (*use)(void);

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
    sem_init(&used, 0, 0);
    sem_init(&unloaded, 0, 0);
    for (int i = 0; i < 20; ++i) {
        void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!h) { fprintf(stderr, "%s\n", dlerror()); return 1; }
        use = (void (*)(void))dlsym(h, "use_scopes");
        if (!use) return 2;
        pthread_t t;
        pthread_create(&t, 0, work, 0);
        sem_wait(&used);
        dlclose(h);
        if (mapped("libexit.so")) return 3;
        sem_post(&unloaded);
        pthread_join(t, 0);
    }
    puts("ok");
    return 0;
}
