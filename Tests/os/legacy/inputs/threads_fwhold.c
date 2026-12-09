/* crash_handler_threads.k's FWHOLD case (no RUN line): the calling thread
 * enters the firmware gate and, inside the call, sets *flag and yields for
 * good, so it holds the gate's lock the way a thread stopped mid-print
 * would. */
void os_uefi_gate(void (*fn)(void *), void *arg);
void os_thread_yield(void);

static void threads_fw_hold_call(void *flag) {
    __atomic_store_n((unsigned int *)flag, 1u, __ATOMIC_RELEASE);
    for (;;) {
        os_thread_yield();
    }
}

void threads_fw_hold(unsigned int *flag) { os_uefi_gate(threads_fw_hold_call, flag); }
