// Holds a thread in the scope stack's exit hook, at its call of
// pthread_setspecific, while main calls exit(). An atexit handler that runs
// after the hook's own then makes a key and lets the thread go on: the new
// key's destructor must not run, the program never sets it.
#define _GNU_SOURCE
#include "exit_process.h"
#include <dlfcn.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

void use_scopes(void);

static sem_t         inside, go;
static pthread_t     thread;
static pthread_key_t mine;
static int           held, foreign;

static __thread int ending;

int pthread_setspecific(pthread_key_t key, const void *value) {
    int (*next)(pthread_key_t, const void *) =
        (int (*)(pthread_key_t, const void *))dlsym(RTLD_NEXT, "pthread_setspecific");
    // the hook counts its rounds in the value's low bits
    if (ending && !held && ((uintptr_t)value & 3) == 1) {
        held = 1;
        puts("held");
        sem_post(&inside);
        sem_wait(&go);
    }
    return next(key, value);
}

static void mine_exit(void *value) {
    (void)value;
    foreign = 1;
}

static void after_hook(void) {
    if (pthread_key_create(&mine, mine_exit) != 0) { puts("FAIL: no key"); }
    sem_post(&go);
    pthread_join(thread, 0);
    puts(foreign ? "FAIL: the new key held a value the program never set" : "ok");
}

static void *work(void *arg) {
    use_scopes();
    ending = 1;
    return arg;
}

int exit_process_main(void) {
    sem_init(&inside, 0, 0);
    sem_init(&go, 0, 0);
    atexit(after_hook); // before the hook's, so it runs after it
    pthread_create(&thread, 0, work, 0);
    sem_wait(&inside);
    exit(0);
}
