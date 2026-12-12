/* C half of threads_fw_main.k (no RUN line): two firmware calls that must not
 * overlap. Each goes through the firmware gate (thread_rt.c); the main
 * thread's call yields inside the gate, as a preemption there would switch
 * it out, and another thread's call checks whether the main thread's is
 * still open when its own runs. */
void os_uefi_gate(void (*fn)(void *), void *arg);
void os_thread_yield(void);

static unsigned int open_call;
static unsigned int overlapped;

static void threads_fw_main_fn(void *unused) {
    (void)unused;
    __atomic_store_n(&open_call, 1u, __ATOMIC_RELEASE);
    for (int i = 0; i < 3000; ++i) {
        os_thread_yield();
    }
    __atomic_store_n(&open_call, 0u, __ATOMIC_RELEASE);
}

static void threads_fw_other_fn(void *unused) {
    (void)unused;
    if (__atomic_load_n(&open_call, __ATOMIC_ACQUIRE)) {
        __atomic_store_n(&overlapped, 1u, __ATOMIC_RELEASE);
    }
}

void         threads_fw_main_call(void) { os_uefi_gate(threads_fw_main_fn, 0); }
void         threads_fw_other_call(void) { os_uefi_gate(threads_fw_other_fn, 0); }
unsigned int threads_fw_overlapped(void) { return __atomic_load_n(&overlapped, __ATOMIC_ACQUIRE); }
