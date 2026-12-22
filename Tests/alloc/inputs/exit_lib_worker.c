// Fixture, linked with exit_lib.k: a library with a thread of its own, as one
// with a thread pool has. Its exit handler, registered at load, runs after the
// scope stack's and waits for the thread.
#include <pthread.h>
#include <stdlib.h>

void use_scopes(void);

static pthread_t thread;
static void (*let_go)(void);

static void *work(void *arg) {
    use_scopes();
    return arg;
}

void start_worker(void (*release)(void)) {
    let_go = release;
    pthread_create(&thread, 0, work, 0);
}

static void join(void) {
    if (let_go) {
        let_go();
        pthread_join(thread, 0);
    }
}

__attribute__((constructor)) static void load(void) { atexit(join); }
