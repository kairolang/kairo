// Links one library and loads two more. Unloading the first leaves a thread
// that started between the two loads free to end, and threads started later
// still give their heaps back.

#include <dlfcn.h>
#include <pthread.h>
#include <semaphore.h>
#include <stdio.h>
#include <unistd.h>

void use_heap(void);

static sem_t used, unloaded;

static void *held(void *arg) {
    use_heap();
    sem_post(&used);
    sem_wait(&unloaded);
    return arg;
}

static void *brief(void *arg) {
    use_heap();
    return arg;
}

static long resident_pages(void) {
    long  size = 0, resident = 0;
    FILE *f = fopen("/proc/self/statm", "r");
    if (f == NULL || fscanf(f, "%ld %ld", &size, &resident) != 2) {
        resident = -1;
    }
    if (f != NULL) {
        fclose(f);
    }
    return resident;
}

int main(int argc, char **argv) {
    if (argc != 3) {
        return 2;
    }
    sem_init(&used, 0, 0);
    sem_init(&unloaded, 0, 0);
    void     *first = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    pthread_t thread;
    if (first == NULL || pthread_create(&thread, NULL, held, NULL) != 0) {
        return 2;
    }
    sem_wait(&used);
    if (dlopen(argv[2], RTLD_NOW | RTLD_LOCAL) == NULL || dlclose(first) != 0) {
        return 2;
    }
    sem_post(&unloaded);
    pthread_join(thread, NULL);

    long before = resident_pages();
    for (int i = 0; i < 400; ++i) {
        if (pthread_create(&thread, NULL, brief, NULL) != 0) {
            return 2;
        }
        pthread_join(thread, NULL);
    }
    long grown = (resident_pages() - before) * (sysconf(_SC_PAGESIZE) / 1024);
    if (before < 0 || grown > 32 * 1024) {
        printf("400 ended threads kept %ld KiB\n", grown);
        return 1;
    }
    puts("ok");
    return 0;
}
