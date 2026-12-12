/* C half of crash_heap_hold.k (no RUN line): a thread that stops inside
 * StaticHeap holding the heap's lock, and the crash owner's way into the same
 * heap afterwards. The grow hook is what StaticHeap calls, with its lock
 * held, when a request fits nowhere: this one never returns once armed. */
#include <stddef.h>

void           kairo_static_heap_set_grow(unsigned char *(*hook)(size_t, size_t *));
unsigned char *kairo_rt_heap_static_alloc(size_t size, size_t align, int zero);
void           os_thread_yield(void);

static unsigned int armed;
static unsigned int stuck;

static unsigned char *threads_heap_grow(size_t min, size_t *len) {
    (void)min;
    if (__atomic_load_n(&armed, __ATOMIC_ACQUIRE)) {
        __atomic_store_n(&stuck, 1u, __ATOMIC_RELEASE);
        for (;;) {
            os_thread_yield();
        }
    }
    *len = 0;
    return 0;
}

void threads_heap_install(void) { kairo_static_heap_set_grow(threads_heap_grow); }

/* The calling thread asks StaticHeap for more than it has and stops in the
 * grow hook, holding the lock for good. */
void threads_heap_hold(void) {
    __atomic_store_n(&armed, 1u, __ATOMIC_RELEASE);
    kairo_rt_heap_static_alloc((size_t)1 << 30, 16, 0);
}

unsigned int threads_heap_held(void) { return __atomic_load_n(&stuck, __ATOMIC_ACQUIRE); }

/* A small request, which fits in what the heap has: 1 when it got memory. */
int threads_heap_probe(void) { return kairo_rt_heap_static_alloc(4096, 16, 0) != 0; }
