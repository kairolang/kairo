/* The test's end of thread_rt.c (no RUN line; threads_late_lent_uefi.k puts
 * it after a copy of the library's): what the scheduler knows of its one
 * lent core. */

/* 1 while the lent core is in the image */
uint32_t late_in_image(void) { return __atomic_load_n(&os_cores[1].entered, __ATOMIC_ACQUIRE); }

static void late_ask_back(void *kept) {
    os_thread_ebs_before();
    *(uint32_t *)kept = __atomic_load_n(&os_cores[1].state, __ATOMIC_ACQUIRE) == OS_CORE_ONLINE;
    os_thread_ebs_after(0);
}

/* Asks the core back as ExitBootServices does, then lends it again as one
 * that failed does: 1 if the core stayed on its loan. */
uint32_t late_kept(void) {
    uint32_t kept = 1;
    os_uefi_gate(late_ask_back, &kept);
    return kept;
}
