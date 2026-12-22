// Holds a thread in the scope stack's exit hook while main calls exit(): at its
// call of pthread_setspecific as the thread ends, or, for exit_process_main(1),
// at its call of __cxa_atexit as the thread arms the hook, the handler
// registered. An atexit handler that runs after the hook's own then makes a key
// and lets the thread go on: the new key's destructor must not run, the program
// never sets it.
//
// exit_process_main(2) forks with the thread held as for 1. glibc's
// pthread_once arms the hook a second time in the child, so two handlers are
// registered there when it calls exit(), and the thread let go on is one of the
// child's own that opens its first scope.
#define _GNU_SOURCE
#include "exit_process.h"
#include <dlfcn.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

void use_scopes(void);

static sem_t         inside, go;
static pthread_t     thread;
static pthread_key_t mine;
static int           held, foreign;

static __thread int ending, arming;

static int (*next_atexit)(void (*)(void *), void *, void *);
static int (*next_set)(pthread_key_t, const void *);

// the C library and the runtime may call either before main, on one thread
static void look_up(void) {
    if (next_set) { return; }
    next_atexit = (int (*)(void (*)(void *), void *, void *))dlsym(RTLD_NEXT, "__cxa_atexit");
    next_set    = (int (*)(pthread_key_t, const void *))dlsym(RTLD_NEXT, "pthread_setspecific");
}

static void hold(void) {
    held = 1;
    puts("held");
    sem_post(&inside);
    sem_wait(&go);
}

// a static object's destructor comes with its object, the hook's handler with
// no argument
int __cxa_atexit(void (*fn)(void *), void *arg, void *dso) {
    look_up();
    int made = next_atexit(fn, arg, dso);
    if (arming && !held && !arg) { hold(); }
    return made;
}

int pthread_setspecific(pthread_key_t key, const void *value) {
    look_up();
    // the hook counts its rounds in the value's low bits
    if (ending && !held && ((uintptr_t)value & 3) == 1) { hold(); }
    return next_set(key, value);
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
    arming = arg != 0;
    use_scopes();
    ending = 1;
    return arg;
}

static void *work_late(void *arg) {
    sem_wait(&go);
    use_scopes();
    return arg;
}

int exit_process_main(int moment) {
    alarm(60);
    look_up();
    sem_init(&inside, 0, 0);
    sem_init(&go, 0, 0);
    atexit(after_hook); // before the hook's, so it runs after it
    pthread_create(&thread, 0, work, moment ? &held : 0);
    sem_wait(&inside);
    if (moment == 2) {
        fflush(stdout);
        pid_t child = fork();
        if (child != 0) {
            int status = 1;
            waitpid(child, &status, 0);
            _exit(status != 0);
        }
        alarm(60); // a child inherits none
        use_scopes();
        pthread_create(&thread, 0, work_late, 0);
    }
    exit(0);
}
